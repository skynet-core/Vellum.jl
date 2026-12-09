"""Parse an index that can be converted safely between file and Julia indexing."""
function integer(node,key;minimum=0)
    n = tryparse(Int64,required(node,key))
    !isnothing(n) && minimum<=n<=typemax(Int32) || throw(ArgumentError("invalid 3MF integer $key"))
    return Int(n)
end

"""Parse a finite coordinate or affine matrix coefficient."""
function number(text)
    value = tryparse(Float64,text)
    !isnothing(value) && isfinite(value) || throw(ArgumentError("invalid 3MF number $(repr(text))"))
    return value
end

"""Read one build or component reference in the document's native units."""
function item(node)
    attrs(node,node.name=="item" ? ("objectid","transform","partnumber",PRODUCTION_UUID) : ("objectid","transform",PRODUCTION_UUID))
    children(node,CORE,())
    matrix = M.PRINT_IDENTITY
    if haskey(node,"transform")
        args = split(node["transform"])
        length(args)==12 || throw(ArgumentError("3MF transform needs 12 values"))
        matrix = ntuple(i->number(args[i]),12)
    end
    return M.ThreeMFItem(integer(node,"objectid";minimum=1),matrix,attr(node,"partnumber",""),production_uuid(node))
end

"""Read one object and charge its stored geometry before allocating coordinate records."""
function object(node,budget,limits)
    attrs(node,("id","name","partnumber","type",PRODUCTION_UUID))
    id = integer(node,"id";minimum=1)
    kind = attr(node,"type","model")
    kind in ("model","surface","support","solidsupport","other") || throw(ArgumentError("unknown 3MF object type $kind"))
    contents = children(node,CORE,("mesh","components"))
    length(contents)==1 || throw(ArgumentError("3MF object needs one mesh or component list"))
    body = only(contents)
    attrs(body,())
    vertices = NTuple{3,Float64}[]
    triangles = NTuple{3,Int}[]
    components = M.ThreeMFItem[]
    if body.name=="mesh"
        arrays = children(body,CORE,("vertices","triangles"))
        length(arrays)==2 && arrays[1].name=="vertices" && arrays[2].name=="triangles" || throw(ArgumentError("3MF mesh requires vertices then triangles"))
        foreach(n->attrs(n,()),arrays)
        for v in children(arrays[1],CORE,("vertex",))
            (budget[1]+=1)<=limits.max_vertices || throw(ArgumentError("3MF vertex budget exceeded"))
            attrs(v,("x","y","z"))
            children(v,CORE,())
            push!(vertices,ntuple(i->number(required(v,("x","y","z")[i])),3))
        end
        for t in children(arrays[2],CORE,("triangle",))
            (budget[2]+=1)<=min(limits.max_faces,limits.max_corners÷3) || throw(ArgumentError("3MF face budget exceeded"))
            attrs(t,("v1","v2","v3"))
            children(t,CORE,())
            push!(triangles,ntuple(i->integer(t,("v1","v2","v3")[i])+1,3))
        end
    else
        for c in children(body,CORE,("component",))
            (budget[3]+=1)<=limits.max_corners || throw(ArgumentError("3MF component budget exceeded"))
            push!(components,item(c))
        end
        isempty(components) && throw(ArgumentError("empty 3MF components"))
    end
    return M.ThreeMFObject(id,attr(node,"name",""),attr(node,"partnumber",""),Symbol(kind),vertices,triangles,components,production_uuid(node))
end

"""Read Core metadata, ordered resource definitions and the build's instance list."""
function read_model(model,limits)
    attrs(model,("unit","xml:lang","requiredextensions"))
    isempty(strip(attr(model,"requiredextensions",""))) || throw(ArgumentError("unsupported required 3MF extensions: "*model["requiredextensions"]))
    unit = attr(model,"unit","millimeter")
    any(k->string(k)==unit,keys(M.PRINT_UNITS)) || throw(ArgumentError("unsupported 3MF unit $unit"))
    props = Pair{String,String}[]
    objects = M.ThreeMFObject[]
    build = M.ThreeMFItem[]
    build_uuid = nothing
    seen = String[]
    budget = zeros(Int,3)
    for part in children(model,CORE,("metadata","resources","build"))
        if part.name=="metadata"
            isempty(seen) || throw(ArgumentError("3MF metadata must precede resources"))
            attrs(part,("name",))
            children(part,CORE,())
            name = required(part,"name")
            occursin(':',name) && throw(ArgumentError("namespaced 3MF metadata outside the Core profile"))
            push!(props,name=>part.content)
        elseif part.name=="resources"
            push!(seen,part.name)
            attrs(part,())
            for n in children(part,CORE,("object",))
                push!(objects,object(n,budget,limits))
            end
        else
            push!(seen,part.name)
            attrs(part,(PRODUCTION_UUID,))
            build_uuid = production_uuid(part)
            for n in children(part,CORE,("item",))
                length(build)<limits.max_corners || throw(ArgumentError("3MF build item budget exceeded"))
                push!(build,item(n))
            end
        end
    end
    seen==["resources","build"] || throw(ArgumentError("3MF model requires one resources section followed by one build"))
    asset = M.ThreeMFAsset(Symbol(unit),attr(model,"xml:lang",""),props,objects,build,build_uuid)
    M.validate_print(asset,limits)
    return asset
end
