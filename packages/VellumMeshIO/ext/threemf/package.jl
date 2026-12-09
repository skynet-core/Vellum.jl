"""Validate a relative OPC part name without accessing the filesystem."""
function part_name(s)
    if isempty(s) || occursin(r"[\\:%?#\x00-\x1f]",s) || any(p->p in ("",".",".."),split(s,'/'))
        throw(ArgumentError("unsafe or unsupported 3MF part name $(repr(s))"))
    end
    return s
end

"""Bound the classic ZIP directory count before the archive reader allocates entries."""
function zip_entries(data)
    n = length(data)
    u16(i) = Int(data[i]) | (Int(data[i+1])<<8)
    for i in n-21:-1:max(1,n-65557)
        data[i]==0x50 && data[i+1]==0x4b && data[i+2]==5 && data[i+3]==6 || continue
        i+21+u16(i+20)==n || continue
        u16(i+4)==0 && u16(i+6)==0 && u16(i+8)==u16(i+10) || throw(ArgumentError("multi-disk 3MF ZIP is unsupported"))
        3<=u16(i+10)<=64 || throw(ArgumentError("3MF ZIP entry count outside the single-model profile"))
        return u16(i+10)
    end
    throw(ArgumentError("invalid 3MF ZIP end record"))
end

"""Require UTF-8, exclude DTD/entity declarations and bound tag/attribute allocation before parsing."""
function xml_root(bytes,namespace,tag,limits)
    text = String(bytes)
    isvalid(text) && !occursin('\0',text) || throw(ArgumentError("3MF XML must use UTF-8"))
    occursin(r"<!\s*(DOCTYPE|ENTITY)",text) && throw(ArgumentError("3MF XML DTDs and entities are unsupported"))
    encoding = match(r"^\ufeff?<\?xml\s+[^?]*encoding\s*=\s*['\"]([^'\"]+)['\"]"i,text)
    isnothing(encoding) || lowercase(encoding.captures[1]) in ("utf-8","utf8") || throw(ArgumentError("3MF XML must use UTF-8"))
    Int128(ncodeunits(text))+Int128(count(==('<'),text))*128+Int128(count(==('='),text))*128 <= limits.max_decoded_bytes ||
        throw(ArgumentError("3MF XML tree exceeds decoded byte budget"))
    root = X.root(X.parsexml(text;noblanks=true))
    root.name==tag && root.namespace==namespace || throw(ArgumentError("expected 3MF $tag in namespace $namespace"))
    return root
end

"""Check supported attribute names and namespaces, including xml:lang."""
function attrs(node,allowed)
    for a in X.eachattribute(node)
        name = isnothing(a.namespace) ? a.name : a.namespace==XML ? "xml:"*a.name : "{"*a.namespace*"}"*a.name
        name in allowed || throw(ArgumentError("unsupported 3MF $(node.name) attribute $name"))
    end
end
"""Read a Production UUID by expanded namespace, independent of prefix."""
function production_uuid(node)
    for attribute in X.eachattribute(node)
        attribute.namespace == PRODUCTION && attribute.name == "UUID" && return String(attribute.content)
    end
    return nothing
end
attr(n,key,default) = haskey(n,key) ? n[key] : default
required(n,key) = haskey(n,key) ? n[key] : throw(ArgumentError("missing 3MF $(n.name) attribute $key"))

"""Enumerate element children and reject unsupported extension elements before conversion."""
function children(node,namespace,allowed)
    nodes = X.elements(node)
    for n in nodes
        n.namespace==namespace && n.name in allowed || throw(ArgumentError("unsupported 3MF element $(n.name) in $(node.name)"))
    end
    return nodes
end

"""Resolve the one internal model relationship against the OPC content-type declarations."""
function model_path(rels,types,names)
    attrs(rels,())
    links = children(rels,RELS,("Relationship",))
    length(links)==1 || throw(ArgumentError("3MF geometry profile requires one model relationship; thumbnails, signatures and attachments are unsupported"))
    link = only(links)
    attrs(link,("Id","Target","Type","TargetMode"))
    children(link,RELS,())
    required(link,"Type")==ROOT_MODEL && !isempty(required(link,"Id")) && attr(link,"TargetMode","Internal")=="Internal" || throw(ArgumentError("expected an internal 3MF model relationship"))
    raw = required(link,"Target")
    target = lowercase(part_name(startswith(raw,"/") ? chop(raw;head=1,tail=0) : raw))
    haskey(names,target) || throw(ArgumentError("missing 3MF start part $target"))
    attrs(types,())
    defaults,overrides = Dict{String,String}(),Dict{String,String}()
    for node in children(types,TYPES,("Default","Override"))
        default = node.name=="Default"
        key = default ? "Extension" : "PartName"
        attrs(node,(key,"ContentType"))
        children(node,TYPES,())
        table = default ? defaults : overrides
        name = lowercase(required(node,key))
        haskey(table,name) && throw(ArgumentError("duplicate 3MF content type declaration"))
        table[name] = required(node,"ContentType")
    end
    get(overrides,"/"*target,get(defaults,last(split(target,'.')),""))==CONTENT || throw(ArgumentError("invalid 3MF model content type"))
    get(overrides,"/_rels/.rels",get(defaults,"rels",""))==REL_CONTENT || throw(ArgumentError("invalid OPC relationships content type"))
    return target
end

"""Read a bounded ZIP, validate its CRCs and dispatch its single Core model part."""
function read_print(data,limits)
    expected = zip_entries(data)
    archive = Z.ZipReader(data)
    Z.zip_nentries(archive)==expected || throw(ArgumentError("invalid 3MF directory size"))
    names = Dict{String,Int}()
    total = Int128(0)
    for i in 1:expected
        name = Z.zip_name(archive,i)
        directory = Z.zip_isdir(archive,i)
        key = lowercase(part_name(directory ? chop(name) : name))
        Z.zip_compression_method(archive,i) in (0,8) || throw(ArgumentError("3MF entries must use stored or deflate compression"))
        iszero(Z.zip_general_purpose_bit_flag(archive,i)&0x41) || throw(ArgumentError("encrypted 3MF entries are unsupported"))
        total += Z.zip_uncompressed_size(archive,i)
        total<=limits.max_decoded_bytes || throw(ArgumentError("3MF decompression budget exceeded"))
        if directory
            iszero(Z.zip_uncompressed_size(archive,i)) || throw(ArgumentError("3MF directory has payload"))
        else
            haskey(names,key) && throw(ArgumentError("duplicate 3MF OPC part"))
            names[key] = i
        end
    end
    length(names)==3 || throw(ArgumentError("3MF single-model geometry profile does not support extra package parts, thumbnails or production extensions"))
    function readpart(name,ns,root)
        haskey(names,name) || throw(ArgumentError("3MF package lacks $name"))
        return xml_root(Z.zip_readentry(archive,names[name]),ns,root,limits)
    end
    rels = readpart("_rels/.rels",RELS,"Relationships")
    types = readpart("[content_types].xml",TYPES,"Types")
    path = model_path(rels,types,names)
    return read_model(readpart(path,CORE,"model"),limits)
end
