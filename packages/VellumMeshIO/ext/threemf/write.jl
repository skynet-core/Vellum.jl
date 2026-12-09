"""Escape XML attributes and metadata, preserving whitespace and rejecting invalid XML 1.0 codepoints."""
function xml_text(s)
    isvalid(s) && all(c -> c in ('\n','\t','\r') || '\u0020'<=c<='\ud7ff' || '\ue000'<=c<='\ufffd' || '\U00010000'<=c<='\U0010ffff',s) ||
        throw(ArgumentError("invalid 3MF XML text"))
    return replace(s,"&"=>"&amp;","<"=>"&lt;",">"=>"&gt;","\""=>"&quot;","\r"=>"&#13;","\n"=>"&#10;","\t"=>"&#9;")
end

"""Write one XML start or empty tag, quoting each supplied attribute."""
function tag(io,name,attributes;empty=false)
    print(io,'<',name)
    for (key,value) in attributes
        print(io,' ',key,"=\"",xml_text(string(value)),'"')
    end
    write(io,empty ? "/>\n" : ">\n")
end

"""Serialize a build item or component using the file's transform ordering."""
function write_item(io,name,item)
    fields = Pair{String,String}["objectid"=>string(item.objectid)]
    item.transform==M.PRINT_IDENTITY || push!(fields,"transform"=>join(item.transform,' '))
    isempty(item.partnumber) || push!(fields,"partnumber"=>item.partnumber)
    isnothing(item.uuid) || push!(fields,"p:UUID"=>item.uuid)
    tag(io,name,fields;empty=true)
end

"""Serialize mesh resources and build items without losing instancing or native units."""
function model_xml(asset,limits)
    io = IOBuffer()
    check() = position(io)<=limits.max_decoded_bytes || throw(ArgumentError("3MF XML byte budget exceeded"))
    write(io,"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
    fields = ["xmlns"=>CORE,"unit"=>string(asset.unit)]
    any_uuid = !isnothing(asset.build_uuid) || any(o -> !isnothing(o.uuid) || any(i -> !isnothing(i.uuid),o.components),asset.objects) || any(i -> !isnothing(i.uuid),asset.build)
    any_uuid && push!(fields,"xmlns:p"=>PRODUCTION)
    isempty(asset.language) || push!(fields,"xml:lang"=>asset.language)
    tag(io,"model",fields)
    for (name,text) in asset.metadata
        !isempty(name) && !occursin(':',name) || throw(ArgumentError("expected unqualified 3MF metadata name"))
        print(io,"<metadata name=\"",xml_text(name),"\">",xml_text(text),"</metadata>\n")
        check()
    end
    write(io,"<resources>\n")
    for obj in asset.objects
        fields = ["id"=>string(obj.id),"type"=>string(obj.kind)]
        isempty(obj.name) || push!(fields,"name"=>obj.name)
        isempty(obj.partnumber) || push!(fields,"partnumber"=>obj.partnumber)
        isnothing(obj.uuid) || push!(fields,"p:UUID"=>obj.uuid)
        tag(io,"object",fields)
        if isempty(obj.components)
            write(io,"<mesh><vertices>\n")
            for (x,y,z) in obj.vertices
                print(io,"<vertex x=\"",x,"\" y=\"",y,"\" z=\"",z,"\"/>\n")
                check()
            end
            write(io,"</vertices><triangles>\n")
            for (a,b,c) in obj.triangles
                print(io,"<triangle v1=\"",a-1,"\" v2=\"",b-1,"\" v3=\"",c-1,"\"/>\n")
                check()
            end
            write(io,"</triangles></mesh>\n")
        else
            write(io,"<components>\n")
            for item in obj.components
                write_item(io,"component",item)
                check()
            end
            write(io,"</components>\n")
        end
        write(io,"</object>\n")
    end
    write(io,"</resources>")
    tag(io,"build",isnothing(asset.build_uuid) ? Pair{String,String}[] : ["p:UUID"=>asset.build_uuid])
    for i in asset.build
        write_item(io,"item",i)
        check()
    end
    write(io,"</build></model>\n")
    check()
    return take!(io)
end

"""Publish the three OPC parts into a complete classic ZIP before touching a caller's stream."""
function write_print(io,asset,limits)
    M.validate_print(asset,limits)
    model = model_xml(asset,limits)
    types = "<Types xmlns=\"$TYPES\"><Default Extension=\"rels\" ContentType=\"$REL_CONTENT\"/><Default Extension=\"model\" ContentType=\"$CONTENT\"/></Types>"
    rels = "<Relationships xmlns=\"$RELS\"><Relationship Id=\"rel0\" Type=\"$ROOT_MODEL\" Target=\"/3D/3dmodel.model\"/></Relationships>"
    length(model)+ncodeunits(types)+ncodeunits(rels)<=limits.max_decoded_bytes || throw(ArgumentError("3MF decoded byte budget exceeded"))
    buffer = IOBuffer()
    Z.ZipWriter(buffer) do zip
        Z.zip_writefile(zip,"[Content_Types].xml",codeunits(types))
        Z.zip_writefile(zip,"_rels/.rels",codeunits(rels))
        Z.zip_newfile(zip,"3D/3dmodel.model";compress=true)
        write(zip,model)
    end
    position(buffer)<=limits.max_bytes || throw(ArgumentError("3MF ZIP byte budget exceeded"))
    write(io,take!(buffer))
    return nothing
end
