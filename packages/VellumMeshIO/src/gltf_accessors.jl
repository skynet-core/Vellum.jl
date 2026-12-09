# Static glTF 2.0 validation. Document references and buffer offsets are zero-based.
"""Raise a format diagnostic for a malformed or unsupported glTF value."""
invalid_gltf(message) = throw(ArgumentError("glTF: " * message))
"""Read a required property from a glTF JSON object."""
gltf_required(obj,key) = get(() -> invalid_gltf("missing " * key),obj,key)
"""Check a glTF record and its optional display name before reading its properties."""
function gltf_object(value,key)
    value isa AbstractDict || invalid_gltf(key * " must be an object")
    if haskey(value,"name")
        value["name"] isa AbstractString || invalid_gltf(key * ".name must be a string")
    end
    return value
end

"""Read an optional or required nonempty JSON array."""
function gltf_array(obj,key; required=false)
    haskey(obj,key) || return required ? invalid_gltf("missing " * key) : ()
    values = obj[key]
    values isa AbstractVector && !isempty(values) || invalid_gltf(key * " must be a nonempty array")
    return values
end

"""Accept an integer-valued JSON number and return a machine integer within the supported range."""
function gltf_integer(value,key; minimum=0)::Int
    value isa Real && !(value isa Bool) && isinteger(value) && minimum <= value <= typemax(Int) ||
        invalid_gltf(key * " must be an integer in range")
    return Int(value)
end

"""Check a zero-based file reference and translate it to a Julia index."""
function gltf_index(value,objects,key)
    id = gltf_integer(value,key)
    id < length(objects) || invalid_gltf(key * " reference is out of bounds")
    return id + 1
end

"""Read a finite numeric component with a diagnostic naming its property."""
function gltf_number(value,key)
    value isa Real && !(value isa Bool) && isfinite(Float64(value)) || invalid_gltf(key * " must be finite")
    return Float64(value)
end

"""Read a vector of the exact size prescribed for a glTF property."""
function gltf_vector(obj,key,n)
    values = gltf_required(obj,key)
    values isa AbstractVector && length(values) == n || invalid_gltf(key * " has the wrong dimensions")
    return map(value -> gltf_number(value,key),values)
end

"""Check the document profile before loading sidecars or constructing accessors."""
function check_gltf_header(doc)
    metadata = gltf_object(gltf_required(doc,"asset"),"asset")
    for key in ("copyright","generator")
        haskey(metadata,key) && !(metadata[key] isa AbstractString) && invalid_gltf("asset." * key * " must be a string")
    end
    gltf_required(metadata,"version") == "2.0" || invalid_gltf("expected asset.version 2.0")
    get(metadata,"minVersion","2.0") == "2.0" || invalid_gltf("unsupported minimum glTF version")
    used = gltf_array(doc,"extensionsUsed")
    required = gltf_array(doc,"extensionsRequired")
    for list in (used,required)
        all(ext -> ext isa AbstractString && !isempty(ext),list) && allunique(list) ||
            invalid_gltf("invalid extension list")
    end
    for ext in required
        ext in used || invalid_gltf("required extension missing from extensionsUsed")
        ext == "KHR_materials_unlit" || invalid_gltf("unsupported required extension $(ext)")
    end
    for key in ("animations","skins")
        haskey(doc,key) && invalid_gltf("static triangle interchange does not support " * key)
    end
    return nothing
end

"""Map core accessor component codes to their little-endian storage types."""
const GLTF_COMPONENT_TYPES = Dict(5120=>Int8,5121=>UInt8,5122=>Int16,5123=>UInt16,5125=>UInt32,5126=>Float32)
"""Row and column counts for core glTF scalar, vector and matrix layouts."""
const GLTF_ACCESSOR_SHAPES = Dict("SCALAR"=>(1,1),"VEC2"=>(2,1),"VEC3"=>(3,1),"VEC4"=>(4,1),
                       "MAT2"=>(2,2),"MAT3"=>(3,3),"MAT4"=>(4,4))

"""Component type and storage dimensions. Matrix columns start on four-byte boundaries."""
function gltf_accessor_layout(a)
    T = get(GLTF_COMPONENT_TYPES,
            gltf_integer(gltf_required(a,"componentType"),"accessor.componentType"),nothing)
    isnothing(T) && invalid_gltf("unsupported accessor componentType")
    shape = gltf_required(a,"type")
    dims = get(GLTF_ACCESSOR_SHAPES,shape,nothing)
    isnothing(dims) && invalid_gltf("invalid accessor type")
    rows,cols = dims
    pitch = cols == 1 ? rows*sizeof(T) : 4*cld(rows*sizeof(T),4)
    normalized = get(a,"normalized",false)
    normalized isa Bool || invalid_gltf("accessor.normalized must be boolean")
    normalized && !(T in (Int8,UInt8,Int16,UInt16)) && invalid_gltf("invalid normalized component type")
    count = gltf_integer(gltf_required(a,"count"),"accessor.count";minimum=1)
    return (;T,shape,rows,cols,pitch,width=rows*sizeof(T)+(cols-1)*pitch,count,normalized)
end

"""Validate all buffer references against their declared lengths, including unused views."""
function check_gltf_views(asset)
    buffers = gltf_array(asset.document,"buffers")
    length(buffers) == length(asset.buffers) || invalid_gltf("buffer payload count mismatch")
    sizes = map(eachindex(buffers)) do i
        len = gltf_integer(gltf_required(gltf_object(buffers[i],"buffer"),"byteLength"),"buffer.byteLength";minimum=1)
        len <= length(asset.buffers[i]) || invalid_gltf("buffer is shorter than its byteLength")
        return len
    end
    views = gltf_array(asset.document,"bufferViews")
    for view in views
        gltf_object(view,"bufferView")
        buf = gltf_index(gltf_required(view,"buffer"),buffers,"bufferView.buffer")
        off = gltf_integer(get(view,"byteOffset",0),"bufferView.byteOffset")
        len = gltf_integer(gltf_required(view,"byteLength"),"bufferView.byteLength";minimum=1)
        off <= sizes[buf] && len <= sizes[buf]-off || invalid_gltf("bufferView exceeds declared buffer")
        if haskey(view,"byteStride")
            stride = gltf_integer(view["byteStride"],"bufferView.byteStride")
            4 <= stride <= 252 && stride % 4 == 0 || invalid_gltf("invalid bufferView.byteStride")
        end
        haskey(view,"target") && !(gltf_integer(view["target"],"bufferView.target") in (34962,34963)) &&
            invalid_gltf("invalid bufferView.target")
    end
    return nothing
end

"""Locate the bytes of a strided element sequence using overflow-safe span checks."""
function gltf_accessor_region(asset,part,count,meta; sparse=false)
    views = gltf_array(asset.document,"bufferViews")
    view = views[gltf_index(gltf_required(part,"bufferView"),views,"accessor.bufferView")]
    buffer = asset.buffers[gltf_index(gltf_required(view,"buffer"),asset.buffers,"bufferView.buffer")]
    off = gltf_integer(get(part,"byteOffset",0),"accessor.byteOffset")
    base = gltf_integer(get(view,"byteOffset",0),"bufferView.byteOffset")
    len = gltf_integer(gltf_required(view,"byteLength"),"bufferView.byteLength";minimum=1)
    base <= length(buffer) && len <= length(buffer)-base || invalid_gltf("truncated bufferView")
    off <= len && meta.width <= len-off || invalid_gltf("accessor exceeds bufferView")
    stride = gltf_integer(get(view,"byteStride",meta.pitch*meta.cols),"bufferView.byteStride";minimum=1)
    sparse && (haskey(view,"byteStride") || haskey(view,"target")) && invalid_gltf("invalid sparse bufferView")
    stride >= meta.width && stride % sizeof(meta.T) == 0 || invalid_gltf("invalid accessor stride")
    off % sizeof(meta.T) == 0 && (base+off) % sizeof(meta.T) == 0 || invalid_gltf("misaligned accessor")
    meta.cols > 1 && (base+off) % 4 != 0 && invalid_gltf("misaligned matrix columns")
    count - 1 <= (len-off-meta.width) ÷ stride || invalid_gltf("accessor exceeds bufferView")
    return (;buffer, start=base+off+1,stride)
end

"""Read one little-endian scalar, including unaligned byte storage."""
@inline function gltf_component(bytes,i,::Type{T}) where {T}
    U = sizeof(T) == 1 ? UInt8 : sizeof(T) == 2 ? UInt16 : UInt32
    bits = zero(U)
    @inbounds for j in 0:sizeof(T)-1
        bits |= U(bytes[i+j]) << (8*j)
    end
    return reinterpret(T,bits)
end

"""Read the components of the indexed element of an already bounded byte region."""
@inline function gltf_element(region,i,offsets::NTuple{N,Int},::Type{T}) where {N,T}
    first = region.start + i*region.stride
    value = ntuple(j -> gltf_component(region.buffer,first+offsets[j],T),Val(N))
    return N == 1 ? value[1] : value
end

"""Decode a dense accessor with concrete byte layout and component types for the inner loop."""
function gltf_dense_values(region, count, offsets, ::Type{T}) where {T}
    return [gltf_element(region,i,offsets,T) for i in 0:count-1]
end

"""Expand one checked dense or sparse accessor into its stored component type."""
function gltf_raw_values(asset,a,meta,::Val{N},::Type{T}) where {N,T}
    offsets = ntuple(j -> ((j-1)÷meta.rows)*meta.pitch + ((j-1)%meta.rows)*sizeof(T),Val(N))
    if haskey(a,"bufferView")
        region = gltf_accessor_region(asset,a,meta.count,meta)
    else
        haskey(a,"byteOffset") && invalid_gltf("accessor.byteOffset requires a bufferView")
        region = nothing
    end
    # Check sparse patch ranges before allocating the dense output.
    patch = get(a,"sparse",nothing)
    if haskey(a,"sparse")
        gltf_object(patch,"accessor.sparse")
        n = gltf_integer(gltf_required(patch,"count"),"sparse.count";minimum=1)
        n <= meta.count || invalid_gltf("sparse count exceeds accessor count")
        indices = gltf_object(gltf_required(patch,"indices"),"sparse.indices")
        I = get(GLTF_COMPONENT_TYPES,gltf_integer(gltf_required(indices,"componentType"),"sparse.indices.componentType"),nothing)
        I in (UInt8,UInt16,UInt32) || invalid_gltf("invalid sparse index type")
        idxmeta = (T=I, pitch=sizeof(I), width=sizeof(I), cols=1)
        index_region = gltf_accessor_region(asset,indices,n,idxmeta;sparse=true)
        value_region = gltf_accessor_region(asset,gltf_object(gltf_required(patch,"values"),"sparse.values"),n,meta;sparse=true)
    end
    vals = if isnothing(region)
        fill(N == 1 ? zero(T) : ntuple(_ -> zero(T),Val(N)),meta.count)
    else
        gltf_dense_values(region,meta.count,offsets,T)
    end
    if !isnothing(patch)
        previous = -1
        for i in 0:n-1
            id = gltf_element(index_region,i,(0,),I)
            previous < id < meta.count || invalid_gltf("sparse indices must increase and fit accessor")
            vals[Int(id)+1] = gltf_element(value_region,i,offsets,T)
            previous = Int(id)
        end
    end
    return vals
end

gltf_normalized(x::T) where {T<:Signed} = max(Float64(x)/typemax(T),-1.0)
gltf_normalized(x::T) where {T<:Unsigned} = Float64(x)/typemax(T)
gltf_normalized(v::Tuple) = map(gltf_normalized,v)

"""Read a zero-based glTF accessor as scalar or tuple values with normalization applied."""
function gltf_accessor(asset,index; limits=MeshLimits())
    accessors = gltf_array(asset.document,"accessors")
    a = gltf_object(accessors[gltf_index(index,accessors,"accessor")],"accessor")
    meta = gltf_accessor_layout(a)
    meta.count <= max(limits.max_corners,limits.max_vertices) || invalid_gltf("accessor count budget exceeded")
    gltf_charge_accessor(meta,limits.max_decoded_bytes)
    vals = gltf_raw_values(asset,a,meta,Val(meta.rows*meta.cols),meta.T)
    return meta.normalized ? map(gltf_normalized,vals) : vals
end

"""Charge every dense component once before expanding either implicit or stored glTF data."""
function gltf_charge_accessor(layout,remaining)
    element_bytes = layout.rows * layout.cols * sizeof(layout.T)
    layout.count <= remaining ÷ element_bytes || invalid_gltf("decoded accessor byte budget exceeded")
    return remaining - layout.count * element_bytes
end

"""Check glTF sampler, image, texture and PBR material references before binding primitives."""
function gltf_material_uv_sets(asset)
    d = asset.document
    images = gltf_array(d,"images")
    length(images) == length(asset.images) == length(asset.image_mimes) || invalid_gltf("image payload count mismatch")
    views = gltf_array(d,"bufferViews")
    for (i,image) in enumerate(images)
        gltf_object(image,"image")
        haskey(image,"bufferView") ⊻ haskey(image,"uri") || invalid_gltf("an image requires one source")
        mime = asset.image_mimes[i]
        mime in ("image/png","image/jpeg") || invalid_gltf("unsupported image MIME type")
        if haskey(image,"bufferView")
            view = views[gltf_index(image["bufferView"],views,"image.bufferView")]
            !haskey(view,"target") && !haskey(view,"byteStride") || invalid_gltf("image bufferView has vertex layout")
            gltf_required(image,"mimeType") == mime || invalid_gltf("image MIME type differs from payload")
        else
            image["uri"] isa AbstractString || invalid_gltf("image.uri must be a string")
            get(image,"mimeType",mime) == mime || invalid_gltf("image MIME type differs from payload")
        end
    end
    samplers = gltf_array(d,"samplers")
    for s in samplers
        gltf_object(s,"sampler")
        for (key,valid) in (("magFilter",(9728,9729)),("minFilter",(9728,9729,9984,9985,9986,9987)),
                            ("wrapS",(33071,33648,10497)),("wrapT",(33071,33648,10497)))
            haskey(s,key) && !(gltf_integer(s[key],key) in valid) && invalid_gltf("invalid sampler." * key)
        end
    end
    textures = gltf_array(d,"textures")
    for tex in textures
        gltf_object(tex,"texture")
        gltf_index(gltf_required(tex,"source"),images,"texture.source")
        haskey(tex,"sampler") && gltf_index(tex["sampler"],samplers,"texture.sampler")
    end
    materials = gltf_array(d,"materials")
    sets = [Int[] for _ in materials]
    for (i,m) in enumerate(materials)
        gltf_object(m,"material")
        pbr = gltf_object(get(m,"pbrMetallicRoughness",Dict()),"pbrMetallicRoughness")
        for (owner,key,n) in ((pbr,"baseColorFactor",4),(m,"emissiveFactor",3))
            haskey(owner,key) && !all(x -> 0 <= x <= 1,gltf_vector(owner,key,n)) && invalid_gltf("invalid " * key)
        end
        for key in ("metallicFactor","roughnessFactor")
            haskey(pbr,key) && !(0 <= gltf_number(pbr[key],key) <= 1) && invalid_gltf("invalid " * key)
        end
        get(m,"alphaMode","OPAQUE") in ("OPAQUE","MASK","BLEND") || invalid_gltf("invalid alphaMode")
        get(m,"doubleSided",false) isa Bool || invalid_gltf("doubleSided must be boolean")
        haskey(m,"alphaCutoff") && gltf_number(m["alphaCutoff"],"alphaCutoff") < 0 && invalid_gltf("invalid alphaCutoff")
        extensions = gltf_object(get(m,"extensions",Dict()),"material.extensions")
        if haskey(extensions,"KHR_materials_unlit")
            "KHR_materials_unlit" in gltf_array(d,"extensionsUsed") || invalid_gltf("undeclared KHR_materials_unlit")
            gltf_object(extensions["KHR_materials_unlit"],"KHR_materials_unlit")
        end
        for (owner,key) in ((pbr,"baseColorTexture"),(pbr,"metallicRoughnessTexture"),(m,"normalTexture"),
                            (m,"emissiveTexture"),(m,"occlusionTexture"))
            haskey(owner,key) || continue
            info = gltf_object(owner[key],key)
            gltf_index(gltf_required(info,"index"),textures,key * ".index")
            uv = gltf_integer(get(info,"texCoord",0),key * ".texCoord")
            push!(sets[i],uv)
            key == "normalTexture" && haskey(info,"scale") && gltf_number(info["scale"],"normalTexture.scale")
            if key == "occlusionTexture" && haskey(info,"strength")
                0 <= gltf_number(info["strength"],"occlusionTexture.strength") <= 1 || invalid_gltf("invalid occlusion strength")
            end
        end
    end
    return sets
end

"""Validate the projection parameters of preserved scene cameras."""
function check_gltf_cameras(d)
    for camera in gltf_array(d,"cameras")
        gltf_object(camera,"camera")
        type = gltf_required(camera,"type")
        type in ("orthographic","perspective") || invalid_gltf("unsupported camera type")
        props = gltf_object(gltf_required(camera,type),type)
        near = gltf_number(gltf_required(props,"znear"),"camera.znear")
        if type == "perspective"
            near > 0 || invalid_gltf("perspective znear must be positive")
            gltf_number(gltf_required(props,"yfov"),"camera.yfov") > 0 || invalid_gltf("perspective yfov must be positive")
            if haskey(props,"aspectRatio")
                gltf_number(props["aspectRatio"],"camera.aspectRatio") > 0 || invalid_gltf("invalid camera aspect ratio")
            end
        else
            near >= 0 || invalid_gltf("orthographic znear must be nonnegative")
            for key in ("xmag","ymag")
                iszero(gltf_number(gltf_required(props,key),"camera." * key)) && invalid_gltf("zero camera magnification")
            end
        end
        if type == "orthographic" || haskey(props,"zfar")
            gltf_number(gltf_required(props,"zfar"),"camera.zfar") > near || invalid_gltf("camera zfar must exceed znear")
        end
    end
end

"""Validate node transformations and the single-parent forest without recursive descent."""
function check_gltf_nodes(d)
    check_gltf_cameras(d)
    nodes = gltf_array(d,"nodes")
    owners = zeros(Int,length(nodes))
    for (i,node) in enumerate(nodes)
        gltf_object(node,"node")
        haskey(node,"mesh") && gltf_index(node["mesh"],gltf_array(d,"meshes"),"node.mesh")
        haskey(node,"camera") && gltf_index(node["camera"],gltf_array(d,"cameras"),"node.camera")
        (haskey(node,"weights") || haskey(node,"skin")) && invalid_gltf("skinned and morphed nodes are outside the static profile")
        if haskey(node,"matrix")
            any(k -> haskey(node,k),("translation","scale","rotation")) && invalid_gltf("node mixes matrix and TRS")
            m = gltf_vector(node,"matrix",16)
            (m[4],m[8],m[12],m[16]) == (0,0,0,1) || invalid_gltf("node matrix is not affine")
            cols = ntuple(k -> (m[4*k-3],m[4*k-2],m[4*k-1]),3)
            axes = map(cols) do c
                lr = maximum(abs,c)
                iszero(lr) ? c : map(x -> x/lr,c)
            end
            for (a,b) in ((1,2),(1,3),(2,3))
                abs(sum(axes[a].*axes[b])) <= 1e-5 || invalid_gltf("node matrix contains shear")
            end
        end
        for key in ("translation","scale")
            haskey(node,key) && gltf_vector(node,key,3)
        end
        if haskey(node,"rotation")
            q = gltf_vector(node,"rotation",4)
            isapprox(sum(abs2,q),1;atol=2e-5) || invalid_gltf("node rotation must be a unit quaternion")
        end
        for child in gltf_array(node,"children")
            j = gltf_index(child,nodes,"node.children")
            owners[j] == 0 || invalid_gltf("node has multiple parents or duplicate children")
            owners[j] = i
        end
    end
    roots = iszero.(owners)
    visited = falses(length(nodes))
    for i in eachindex(nodes)
        index = i
        while index != 0 && !visited[index]
            visited[index] = true
            index = owners[index]
        end
        # Mark this path complete by unlinking it. A nonzero revisited owner on
        # our path identifies a cycle; a completed path has owner zero.
        index != 0 && owners[index] != 0 && invalid_gltf("cycle in node hierarchy")
        index = i
        while index != 0
            next = owners[index]
            owners[index] = 0
            index = next
        end
    end
    scenes = gltf_array(d,"scenes")
    for scene in scenes
        refs = gltf_array(gltf_object(scene,"scene"),"nodes")
        allunique(refs) || invalid_gltf("duplicate scene root")
        for ref in refs
            roots[gltf_index(ref,nodes,"scene.nodes")] || invalid_gltf("a scene root cannot have a parent")
        end
    end
    haskey(d,"scene") && gltf_index(d["scene"],scenes,"scene")
    return nothing
end

"""Check an attribute format and return the attribute semantic for its data checks."""
function gltf_semantic(name,m)
    if name in ("POSITION","NORMAL","TANGENT")
        m.shape == (name == "TANGENT" ? "VEC4" : "VEC3") && m.T === Float32 ||
            invalid_gltf("invalid " * name * " accessor type")
        return Symbol(name)
    end
    matchset = match(r"^(TEXCOORD|COLOR)_(0|[1-9][0-9]*)$", name)
    if !isnothing(matchset)
        kind = matchset[1]
        (kind == "COLOR" ? m.shape in ("VEC3","VEC4") : m.shape == "VEC2") ||
            invalid_gltf("invalid " * name * " dimensions")
        (m.T === Float32 || (m.normalized && m.T in (UInt8,UInt16))) || invalid_gltf("invalid " * name * " component type")
        return Symbol(kind)
    end
    startswith(name,"_") && m.T !== UInt32 && return :custom
    invalid_gltf("unsupported vertex attribute " * name)
end

"""Enforce a single usage for a view across primitives and image storage."""
function gltf_view_role!(roles,id,kind)
    existing = get!(roles,Int(id),kind)
    existing == kind || invalid_gltf("bufferView mixes " * string(existing) * " with " * string(kind))
end

"""Validate draw topology and aggregate geometry budgets before reading binary elements."""
function gltf_geometry_usage(d,accessors,metas,uvsets,limits)
    uses = [Set{Symbol}() for _ in accessors]
    indexbounds = fill(typemax(Int),length(accessors))
    views = gltf_array(d,"bufferViews")
    roles = Dict{Int,Symbol}()
    vertex_views = Dict{Int,Int}()
    for image in gltf_array(d,"images")
        haskey(image,"bufferView") && gltf_view_role!(roles,image["bufferView"],:image)
    end
    for a in accessors
        if haskey(a,"sparse")
            sparse = gltf_object(a["sparse"],"accessor.sparse")
            for key in ("indices","values")
                part = gltf_object(gltf_required(sparse,key),key)
                id = gltf_index(gltf_required(part,"bufferView"),views,key * ".bufferView")-1
                gltf_view_role!(roles,id,:sparse)
            end
        end
    end
    faces, corners = 0,0
    totals = Dict{String,Int}()
    seen = Set{Tuple{String,Int}}()
    for mesh in gltf_array(d,"meshes")
        gltf_object(mesh,"mesh")
        haskey(mesh,"weights") && invalid_gltf("morph weights are outside the static profile")
        for p in gltf_array(mesh,"primitives";required=true)
            gltf_object(p,"primitive")
            gltf_integer(get(p,"mode",4),"primitive.mode") == 4 || invalid_gltf("only TRIANGLES primitives are supported")
            haskey(p,"targets") && invalid_gltf("morph targets are outside the static profile")
            attrs = gltf_object(gltf_required(p,"attributes"),"primitive.attributes")
            pos = gltf_index(gltf_required(attrs,"POSITION"),accessors,"POSITION")
            count = metas[pos].count
            for (name,ref) in attrs
                name isa AbstractString || invalid_gltf("invalid attribute name")
                i = gltf_index(ref,accessors,name)
                m,a = metas[i],accessors[i]
                m.count == count || invalid_gltf("primitive attribute counts disagree")
                kind = gltf_semantic(name,m)
                if kind == :POSITION
                    haskey(a,"min") && haskey(a,"max") || invalid_gltf("POSITION requires min and max")
                end
                if kind in (:TEXCOORD,:COLOR)
                    set = tryparse(Int,split(name,'_')[2])
                    isnothing(set) && invalid_gltf("attribute set number too large")
                    set > 0 && !haskey(attrs,string(kind,"_",set-1)) && invalid_gltf("nonconsecutive attribute sets")
                end
                push!(uses[i],kind)
                if !((name,i) in seen)
                    push!(seen,(name,i))
                    used = get(totals,name,0)
                    count <= limits.max_vertices-used || invalid_gltf(name * " exceeds vertex budget")
                    totals[name] = used+count
                end
                if haskey(a,"bufferView")
                    id = gltf_index(a["bufferView"],views,"accessor.bufferView")-1
                    gltf_view_role!(roles,id,:vertices)
                    v = views[id+1]
                    gltf_integer(get(v,"target",34962),"vertex target") == 34962 || invalid_gltf("wrong vertex buffer target")
                    get(v,"byteStride",m.pitch*m.cols) % 4 == 0 && gltf_integer(get(a,"byteOffset",0),"byteOffset") % 4 == 0 ||
                        invalid_gltf("vertex elements must be 4-byte aligned")
                    prior = get!(vertex_views,id,i)
                    prior != i && !haskey(v,"byteStride") && invalid_gltf("shared vertex bufferView requires byteStride")
                end
            end
            if haskey(p,"material")
                i = gltf_index(p["material"],uvsets,"primitive.material")
                for set in uvsets[i]
                    haskey(attrs,"TEXCOORD_" * string(set)) || invalid_gltf("material references absent texture coordinates")
                end
            end
            n = count
            if haskey(p,"indices")
                i = gltf_index(p["indices"],accessors,"primitive.indices")
                m,a = metas[i],accessors[i]
                m.shape == "SCALAR" && m.T in (UInt8,UInt16,UInt32) && !m.normalized ||
                    invalid_gltf("invalid primitive index type")
                push!(uses[i],:indices)
                indexbounds[i] = min(indexbounds[i],count)
                if haskey(a,"bufferView")
                    id = gltf_index(a["bufferView"],views,"accessor.bufferView")-1
                    gltf_view_role!(roles,id,:indices)
                    v = views[id+1]
                    get(v,"target",34963) == 34963 && !haskey(v,"byteStride") || invalid_gltf("invalid index buffer layout")
                end
                n = m.count
            end
            n % 3 == 0 || invalid_gltf("incomplete triangle primitive")
            limits.max_face_corners >= 3 && n <= limits.max_corners-corners &&
                n÷3 <= limits.max_faces-faces || invalid_gltf("triangle or corner budget exceeded")
            corners += n
            faces += n÷3
        end
    end
    return uses,indexbounds
end

"""Compare typed accessor extrema and validate index and direction values."""
function check_gltf_values(vals,meta,a,uses,indexbound)
    channels = meta.rows * meta.cols
    checked_bounds = haskey(a,"min") || haskey(a,"max")
    lo = fill(Inf,channels)
    hi = fill(-Inf,channels)
    indices = :indices in uses
    restart = indices ? typemax(eltype(vals)) : nothing
    tangent = :TANGENT in uses
    check_direction = :NORMAL in uses || tangent
    check_components = checked_bounds || meta.T === Float32
    for value in vals
        if indices
            value < indexbound && value < restart || invalid_gltf("primitive index is out of range")
        end
        if check_direction
            n2 = sum(i -> Float64(value[i])^2,1:3)
            isapprox(n2,1;atol=2e-4) || invalid_gltf("vertex direction must be unit length")
            tangent && abs(value[4]) != 1 && invalid_gltf("invalid tangent handedness")
        end
        if check_components
            for k in 1:channels
                x = Float64(value[k])
                isfinite(x) || invalid_gltf("nonfinite accessor component")
                if checked_bounds
                    lo[k] = min(lo[k],x)
                    hi[k] = max(hi[k],x)
                end
            end
        end
    end
    for (key,actual) in (("min",lo),("max",hi))
        haskey(a,key) || continue
        expected = gltf_vector(a,key,channels)
        for k in 1:channels
            bound = meta.T === Float32 ? Float32(expected[k]) : expected[k]
            actual[k] == bound || invalid_gltf("accessor." * key * " disagrees with stored data")
        end
    end
    return nothing
end

"""Validate a static triangle glTF document and its resolved binary payloads."""
function validate_gltf(asset,limits=MeshLimits())
    d = asset.document
    check_gltf_header(d)
    gltf_binary_budget(asset,limits)
    check_gltf_views(asset)
    uvsets = gltf_material_uv_sets(asset)
    check_gltf_nodes(d)
    accessors = gltf_array(d,"accessors")
    metas = map(a -> gltf_accessor_layout(gltf_object(a,"accessor")),accessors)
    foldl((remaining,layout) -> gltf_charge_accessor(layout,remaining), metas; init=limits.max_decoded_bytes)
    uses,indexbounds = gltf_geometry_usage(d,accessors,metas,uvsets,limits)
    unused_budget = max(limits.max_vertices,limits.max_corners)
    for (i,a) in enumerate(accessors)
        m = metas[i]
        if isempty(uses[i])
            m.count <= unused_budget || invalid_gltf("unused accessor count budget exceeded")
            unused_budget -= m.count
        end
        m.T === UInt32 && !isempty(uses[i]) && !(:indices in uses[i]) && invalid_gltf("uint32 is restricted to indices")
        vals = gltf_raw_values(asset,a,m,Val(m.rows*m.cols),m.T)
        check_gltf_values(vals,m,a,uses[i],indexbounds[i])
    end
    return asset
end
