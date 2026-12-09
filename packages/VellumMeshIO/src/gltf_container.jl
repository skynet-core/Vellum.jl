const GLB_MAGIC = 0x46546c67
const GLB_JSON = 0x4e4f534a
const GLB_BIN = 0x004e4942

"""Read the core GLB 2.0 chunks and retain opaque chunks following them."""
function glb_chunks(data)
    input = IOBuffer(data)
    word() = ltoh(read(input, UInt32))
    length(data) >= 20 && word() == GLB_MAGIC || throw(ArgumentError("invalid GLB header"))
    word() == 2 || throw(ArgumentError("unsupported GLB version"))
    word() == length(data) || throw(ArgumentError("GLB length differs from file size"))
    json, binary = nothing, nothing
    extra = Pair{UInt32,Vector{UInt8}}[]
    i = 0
    while !eof(input)
        bytesavailable(input) >= 8 || throw(ArgumentError("truncated GLB chunk header"))
        n, kind = word(), word()
        iszero(n % 4) && n <= bytesavailable(input) || throw(ArgumentError("invalid GLB chunk length"))
        i += 1
        if i == 1
            kind == GLB_JSON || throw(ArgumentError("expected the GLB JSON chunk first"))
            json = read(input, Int(n))
        elseif kind == GLB_BIN
            i == 2 || throw(ArgumentError("the GLB binary chunk must be second"))
            binary = read(input, Int(n))
        elseif kind == GLB_JSON
            throw(ArgumentError("duplicate GLB JSON chunk"))
        else
            push!(extra, kind => read(input, Int(n)))
        end
    end
    return json, binary, extra
end

"""Check nesting before recursive parsing and select exact storage for long JSON integers."""
function gltf_json_inttype(bytes)
    depth = 0
    digits = 0
    wide = quoted = escaped = false
    for byte in bytes
        if quoted
            if escaped
                escaped = false
            elseif byte == 0x5c
                escaped = true
            elseif byte == 0x22
                quoted = false
            end
        elseif 0x30 <= byte <= 0x39
            digits += 1
            # Guard arbitrary-precision parsing work before feeding the JSON parser.
            digits <= 1024 || throw(ArgumentError("glTF JSON numeric literal exceeds 1024 consecutive digits"))
            wide |= digits == 19
        else
            digits = 0
            if byte == 0x22
                quoted = true
            elseif byte in (0x5b, 0x7b)
                depth += 1
                depth <= 256 || throw(ArgumentError("glTF JSON nesting exceeds 256 levels"))
            elseif byte in (0x5d, 0x7d)
                depth -= 1
                depth >= 0 || throw(ArgumentError("unbalanced glTF JSON"))
            end
        end
    end
    return wide ? BigInt : Int64
end

"""Read JSON as an object and disallow JavaScript nonfinite literals."""
function gltf_json_document(bytes)
    inttype = gltf_json_inttype(bytes)
    source = String(bytes)
    isvalid(source) || throw(ArgumentError("glTF JSON must be UTF-8"))
    document = try
        JSON.parse(source; allownan=false, inttype)
    catch err
        err isa ErrorException || rethrow()
        throw(ArgumentError("invalid glTF JSON: $(err.msg)"))
    end
    document isa Dict{String,Any} || throw(ArgumentError("glTF root must be a JSON object"))
    return document
end

"""Check object records before resolving their binary resources."""
function container_records(doc, key)
    records = gltf_array(doc, key)
    foreach(r -> gltf_object(r, key), records)
    return records
end

"""Check JSON values, declared extension objects and opaque application metadata."""
function container_json_check(value, used, depth=0; opaque=false)
    depth <= 256 || throw(ArgumentError("glTF JSON nesting exceeds 256 levels"))
    if value isa AbstractDict
        for (key, item) in value
            key isa AbstractString && isvalid(key) || throw(ArgumentError("expected a UTF-8 glTF JSON key"))
            if !opaque && key == "extensions"
                item isa AbstractDict || throw(ArgumentError("glTF extensions must be an object"))
                for (name, payload) in item
                    name in used && payload isa AbstractDict ||
                        throw(ArgumentError("undeclared or malformed glTF extension $name"))
                end
            end
            container_json_check(item, used, depth+1; opaque=opaque || key in ("extras","extensions"))
        end
    elseif value isa Union{AbstractVector,Tuple}
        for item in value
            container_json_check(item, used, depth+1; opaque)
        end
    elseif value isa AbstractString
        isvalid(value) || throw(ArgumentError("invalid glTF JSON string"))
    elseif value isa Union{Integer,AbstractFloat}
        isfinite(value) || throw(ArgumentError("nonfinite glTF JSON number"))
    elseif !isnothing(value)
        throw(ArgumentError("unsupported glTF JSON value of type $(typeof(value))"))
    end
    return nothing
end

"""Decode percent escapes in a UTF-8 URI component."""
function container_unescape(value)
    occursin('%', value) || return value
    bytes = codeunits(value)
    result = UInt8[]
    sizehint!(result, length(bytes))
    i = 1
    while i <= length(bytes)
        if bytes[i] == UInt8('%')
            i + 2 <= length(bytes) || throw(ArgumentError("incomplete escape in glTF resource URI"))
            hex = String(UInt8[bytes[i+1], bytes[i+2]])
            isvalid(hex) && all(isxdigit, hex) || throw(ArgumentError("invalid escape in glTF resource URI"))
            push!(result, parse(UInt8, hex; base=16))
            i += 3
        else
            push!(result, bytes[i])
            i += 1
        end
    end
    text = String(result)
    isvalid(text) || throw(ArgumentError("invalid UTF-8 in glTF resource URI"))
    return text
end

"""Translate a relative glTF URI to a sidecar name for the caller's resolver."""
function container_path(uri)
    startswith(uri, '/') && throw(ArgumentError("expected a relative glTF resource path"))
    any(c -> isspace(c) || c in ('?', '#', '\\'), uri) &&
        throw(ArgumentError("expected a percent-encoded relative glTF resource path"))
    segments = split(uri, '/')
    occursin(':', first(segments)) && throw(ArgumentError("unsupported glTF resource URI scheme"))
    parts = map(segments) do segment
        part = container_unescape(segment)
        any(c -> iscntrl(c) || c in ('/', '\\'), part) && throw(ArgumentError("invalid glTF URI path segment"))
        return part
    end
    occursin(r"^[A-Za-z]:", first(parts)) && throw(ArgumentError("expected a relative glTF resource path"))
    return join(parts, '/')
end

"""Load a relative reference or decode a typed base64 data URI."""
function container_resource(uri, resolve, allowed_mimes)
    uri isa AbstractString && !isempty(uri) || throw(ArgumentError("invalid glTF resource URI"))
    startswith(lowercase(first(uri, 5)), "data:") || return (resolve(container_path(uri)), nothing)
    comma = findfirst(==(','), uri)
    !isnothing(comma) || throw(ArgumentError("invalid glTF data URI"))
    header = split(lowercase(SubString(uri, 6, prevind(uri, comma))), ';'; limit=3)
    length(header) == 2 && header[1] in allowed_mimes && header[2] == "base64" ||
        throw(ArgumentError("unsupported glTF data URI media type or encoding"))
    encoded = container_unescape(SubString(uri, nextind(uri, comma)))
    # The Julia decoder also accepts separators outside the base64 alphabet.
    n = ncodeunits(encoded)
    padding = endswith(encoded, "==") ? 2 : Int(endswith(encoded, "="))
    n >= 4 && n % 4 == 0 || throw(ArgumentError("invalid base64 length in glTF data URI"))
    for (i, byte) in enumerate(codeunits(encoded))
        valid = i > n - padding ? byte == 0x3d :
                0x41 <= byte <= 0x5a || 0x61 <= byte <= 0x7a || 0x30 <= byte <= 0x39 || byte in (0x2b, 0x2f)
        valid || throw(ArgumentError("invalid base64 in glTF data URI"))
    end
    return Base64.base64decode(encoded), String(header[1])
end

"""Read declared buffers, stripping external trailers and GLB alignment padding."""
function container_buffers(doc, binary, limits, resolve)
    records = container_records(doc, "buffers")
    buffers = Vector{Vector{UInt8}}()
    for (i, record) in enumerate(records)
        n = gltf_integer(get(record, "byteLength", nothing), "buffer byteLength")
        1 <= n <= limits.max_bytes || throw(ArgumentError("invalid or over-budget glTF buffer size"))
        if haskey(record, "uri")
            bytes, _ = container_resource(record["uri"], resolve, ("application/octet-stream", "application/gltf-buffer"))
            length(bytes) >= n || throw(ArgumentError("truncated glTF buffer $i"))
        else
            i == 1 && !isnothing(binary) || throw(ArgumentError("missing glTF buffer URI or GLB binary chunk"))
            bytes = binary
            n <= length(bytes) && length(bytes) - n <= 3 && all(iszero, view(bytes, n+1:length(bytes))) ||
                throw(ArgumentError("invalid GLB buffer length or padding"))
        end
        push!(buffers, length(bytes) == n ? bytes : bytes[1:n])
    end
    if !isnothing(binary) && !isempty(binary) && (isempty(records) || haskey(first(records), "uri"))
        throw(ArgumentError("unreferenced GLB binary chunk"))
    end
    return buffers
end

"""Get a checked source range for an image bufferView without allocating the slice."""
function container_image_view(views, buffers, id)
    index = gltf_integer(id, "image bufferView")
    index < length(views) || throw(ArgumentError("missing glTF image bufferView"))
    record = views[index+1]
    buffer = gltf_integer(get(record, "buffer", nothing), "bufferView buffer")
    buffer < length(buffers) || throw(ArgumentError("missing glTF image buffer"))
    offset = gltf_integer(get(record, "byteOffset", 0), "bufferView byteOffset")
    n = gltf_integer(get(record, "byteLength", nothing), "bufferView byteLength")
    bytes = buffers[buffer+1]
    n > 0 && offset <= length(bytes) - n || throw(ArgumentError("invalid glTF image bufferView range"))
    return view(bytes, offset+1:offset+n)
end

"""Read one big-endian image-header word without allocating a slice."""
container_be16(b, i) = (Int(b[i]) << 8) | Int(b[i+1])
container_be32(b, i) = (UInt32(container_be16(b,i)) << 16) | UInt32(container_be16(b,i+2))

const CONTAINER_PNG_CRC = map(UInt32(0):UInt32(255)) do v
    for _ in 1:8
        v = isodd(v) ? (v >> 1) ⊻ 0xedb88320 : v >> 1
    end
    return v
end

"""Check PNG critical chunk framing, formats, dimensions and chunk checksums."""
function container_png(bytes)
    pos = 9
    color = -1
    palette = seen_idat = idat_ended = false
    idat_bytes = 0
    while pos <= length(bytes)-11
        count = container_be32(bytes, pos)
        count <= length(bytes)-pos-11 || throw(ArgumentError("truncated glTF PNG chunk"))
        stop = pos + 7 + Int(count)
        kind = container_be32(bytes, pos+4)
        crc = typemax(UInt32)
        for i in pos+4:stop
            @inbounds crc = (crc >> 8) ⊻ CONTAINER_PNG_CRC[Int((crc ⊻ bytes[i]) & 0xff)+1]
        end
        ~crc == container_be32(bytes,stop+1) || throw(ArgumentError("bad glTF PNG checksum"))
        if kind == 0x49484452 # IHDR
            pos == 9 && count == 13 || throw(ArgumentError("invalid glTF PNG IHDR"))
            for j in (pos+8,pos+12)
                0 < container_be32(bytes,j) <= 0x7fffffff || throw(ArgumentError("invalid glTF PNG dimensions"))
            end
            depth, color = bytes[pos+16], bytes[pos+17]
            valid_depth = color == 0 ? depth in (1,2,4,8,16) : color == 3 ? depth in (1,2,4,8) :
                          color in (2,4,6) && depth in (8,16)
            valid_depth && bytes[pos+18] == bytes[pos+19] == 0 && bytes[pos+20] <= 1 ||
                throw(ArgumentError("invalid glTF PNG header"))
        elseif color == -1
            throw(ArgumentError("missing glTF PNG IHDR"))
        elseif kind == 0x504c5445 # PLTE
            !palette && !seen_idat && color ∉ (0,4) && 0 < count <= 768 && count % 3 == 0 ||
                throw(ArgumentError("invalid glTF PNG palette"))
            palette = true
        elseif kind == 0x49444154 # IDAT
            !idat_ended && (color != 3 || palette) || throw(ArgumentError("invalid glTF PNG image chunk order"))
            seen_idat = true
            idat_bytes += count
        elseif kind == 0x49454e44 # IEND
            count == 0 && idat_bytes > 0 && stop+4 == length(bytes) ||
                throw(ArgumentError("invalid glTF PNG ending"))
            return "image/png"
        elseif (kind & 0x20000000) == 0
            throw(ArgumentError("unknown critical glTF PNG chunk"))
        elseif seen_idat
            idat_ended = true
        end
        pos = stop+5
    end
    throw(ArgumentError("missing glTF PNG IEND"))
end

"""Traverse JPEG marker segments and entropy-data escapes to verify frame, scans and EOI."""
function container_jpeg(bytes)
    pos = 3
    frame = scanning = seen_scan = false
    while pos < length(bytes)
        if scanning
            next = findnext(==(0xff),bytes,pos)
            isnothing(next) && break
            pos = next
        end
        bytes[pos] == 0xff || throw(ArgumentError("invalid glTF JPEG marker"))
        while pos < length(bytes) && bytes[pos] == 0xff
            pos += 1
        end
        marker = bytes[pos]
        pos += 1
        if scanning && (marker == 0 || 0xd0 <= marker <= 0xd7)
            continue
        end
        scanning = false
        if marker == 0xd9
            frame && seen_scan || throw(ArgumentError("glTF JPEG has no image scan"))
            return "image/jpeg"
        elseif marker == 0x01
            continue
        end
        marker ∉ (0x00,0xff) && !(0xd0 <= marker <= 0xd8) && pos < length(bytes) ||
            throw(ArgumentError("invalid glTF JPEG marker sequence"))
        count = container_be16(bytes,pos)
        2 <= count <= length(bytes)-pos+1 || throw(ArgumentError("truncated glTF JPEG segment"))
        if 0xc0 <= marker <= 0xcf && marker ∉ (0xc4,0xc8,0xcc)
            count >= 11 && container_be16(bytes,pos+5) != 0 && count == 8 + 3*Int(bytes[pos+7]) ||
                throw(ArgumentError("invalid glTF JPEG frame"))
            frame = true
        elseif marker == 0xda
            frame && count >= 8 && count == 6 + 2*Int(bytes[pos+2]) ||
                throw(ArgumentError("invalid glTF JPEG scan"))
            seen_scan = scanning = true
        end
        pos += count
    end
    throw(ArgumentError("missing glTF JPEG end marker"))
end

"""Recognize and check a core glTF image container without decoding pixels."""
function container_image_mime(bytes)
    length(bytes) >= 8 && view(bytes, 1:8) == UInt8[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a] && return container_png(bytes)
    length(bytes) >= 3 && view(bytes, 1:3) == UInt8[0xff,0xd8,0xff] && return container_jpeg(bytes)
    throw(ArgumentError("expected an encoded glTF PNG or JPEG image"))
end

"""Resolve core images and bound retained image bytes, including overlapping views."""
function container_images(doc, buffers, remaining, resolve)
    images, mimes = Vector{Vector{UInt8}}(), String[]
    views = container_records(doc, "bufferViews")
    for record in container_records(doc, "images")
        haskey(record, "uri") ⊻ haskey(record, "bufferView") ||
            throw(ArgumentError("expected exactly one image URI or bufferView"))
        if haskey(record, "uri")
            bytes, uri_mime = container_resource(record["uri"], resolve, ("image/png", "image/jpeg"))
        else
            haskey(record, "mimeType") || throw(ArgumentError("a glTF bufferView image requires a MIME type"))
            bytes = container_image_view(views, buffers, record["bufferView"])
            uri_mime = nothing
        end
        length(bytes) <= remaining || throw(ArgumentError("glTF image storage exceeds the byte limit"))
        remaining -= length(bytes)
        mime = container_image_mime(bytes)
        (isnothing(uri_mime) || uri_mime == mime) && get(record, "mimeType", mime) == mime ||
            throw(ArgumentError("glTF image MIME type disagrees with its encoded data"))
        push!(images, bytes isa Vector{UInt8} ? bytes : collect(bytes))
        push!(mimes, mime)
    end
    return images, mimes
end

"""Charge actual resource lengths by subtraction, without overflowing a sum of sizes."""
function container_remaining_bytes(resources, remaining)
    for bytes in resources
        length(bytes) <= remaining || throw(ArgumentError("glTF binary resources exceed the byte limit"))
        remaining -= length(bytes)
    end
    return remaining
end

"""Bound the owned binary buffers, image payloads and opaque chunks of an editable glTF asset."""
function gltf_binary_budget(asset, limits)
    remaining = container_remaining_bytes(asset.buffers, limits.max_bytes)
    remaining = container_remaining_bytes(asset.images, remaining)
    container_remaining_bytes((bytes for (_, bytes) in asset.extra_chunks), remaining)
    return nothing
end

"""Load glTF 2.0 or GLB into an asset whose buffers and images are available offline."""
function read_gltf(data::Vector{UInt8}, format::Symbol, limits::MeshLimits, resolve)
    json, binary, extra = format === :glb ? glb_chunks(data) : (data, nothing, Pair{UInt32,Vector{UInt8}}[])
    doc = gltf_json_document(json)
    check_gltf_header(doc)
    container_json_check(doc, get(doc, "extensionsUsed", ()))
    buffers = container_buffers(doc, binary, limits, resolve)
    remaining = container_remaining_bytes(buffers, limits.max_bytes)
    remaining = container_remaining_bytes((bytes for (_, bytes) in extra), remaining)
    images, mimes = container_images(doc, buffers, remaining, resolve)
    asset = GLTFAsset(doc, buffers, images, mimes, extra)
    validate_gltf(asset, limits)
    return asset
end

"""Pad the current binary payload before appending an aligned resource and return its offset."""
function glb_append!(output, bytes)
    write(output, zeros(UInt8, mod(-position(output), 4)))
    offset = position(output)
    write(output, bytes)
    return offset
end

"""Copy only the document records whose storage references change on export."""
function container_output_document(asset)
    doc = copy(asset.document)
    for key in ("buffers", "bufferViews", "images")
        if haskey(doc, key)
            doc[key] = [Dict{String,Any}(r) for r in doc[key]]
        end
    end
    return doc
end

"""Check whether the existing view already contains these encoded image bytes."""
function container_image_stored(asset, record, bytes)
    haskey(record, "bufferView") || return false
    return container_image_view(asset.document["bufferViews"], asset.buffers, record["bufferView"]) == bytes
end

"""Set a self-contained data URI while keeping the resource's name and metadata."""
container_data_uri(mime, bytes) = "data:" * mime * ";base64," * Base64.base64encode(bytes)

"""Identify application metadata that could refer to original buffer indices."""
function container_has_extras(value)
    if value isa AbstractDict
        return haskey(value, "extras") || any(container_has_extras, values(value))
    elseif value isa AbstractVector
        return any(container_has_extras, value)
    end
    return false
end

"""Pack resources for binary glTF. Keep addressable buffer identities when metadata depends on them."""
function glb_pack!(doc, asset)
    bin = IOBuffer()
    records = get(doc, "buffers", [])
    views = get(doc, "bufferViews", Dict{String,Any}[])
    # Plain buffers can be consolidated by translating their view offsets. An
    # opaque extension can refer directly to a buffer, so keep its indices intact.
    merge = isempty(asset.extra_chunks) && isempty(get(doc, "extensionsUsed", [])) && !container_has_extras(doc) &&
            all(r -> all(k -> k in ("uri", "byteLength"), keys(r)), records)
    if merge
        offsets = [glb_append!(bin, bytes) for bytes in asset.buffers]
        for record in views
            delta = offsets[gltf_integer(record["buffer"], "bufferView buffer")+1]
            record["buffer"] = 0
            record["byteOffset"] = delta + gltf_integer(get(record, "byteOffset", 0), "bufferView byteOffset")
        end
    elseif !isempty(records)
        write(bin, first(asset.buffers))
        for i in 2:length(records)
            records[i]["uri"] = container_data_uri("application/octet-stream", asset.buffers[i])
            records[i]["byteLength"] = length(asset.buffers[i])
        end
    end

    for (i, record) in enumerate(get(doc, "images", []))
        bytes, mime = asset.images[i], asset.image_mimes[i]
        if !container_image_stored(asset, record, bytes)
            offset = glb_append!(bin, bytes)
            record["bufferView"] = length(views)
            push!(views, Dict{String,Any}("buffer"=>0, "byteOffset"=>offset, "byteLength"=>length(bytes)))
        end
        delete!(record, "uri")
        record["mimeType"] = mime
    end
    if position(bin) > 0
        if merge || isempty(records)
            doc["buffers"] = [Dict("byteLength"=>position(bin))]
        else
            delete!(records[1], "uri")
            records[1]["byteLength"] = position(bin)
        end
    end
    isempty(views) || (doc["bufferViews"] = views)
    return take!(bin)
end

"""Encode a GLB file with four-byte chunk alignment and little-endian lengths."""
function write_glb(io, doc, binary, extra)
    json = codeunits(JSON.json(doc))
    json_padding = mod(-length(json), 4)
    bin_padding = mod(-length(binary), 4)
    total = UInt64(20) + length(json) + json_padding
    isempty(binary) || (total += UInt64(8) + length(binary) + bin_padding)
    for (kind, bytes) in extra
        kind in (GLB_JSON, GLB_BIN) && throw(ArgumentError("invalid opaque GLB chunk type"))
        length(bytes) % 4 == 0 || throw(ArgumentError("unaligned opaque GLB chunk"))
        total += UInt64(8) + length(bytes)
    end
    total <= typemax(UInt32) || throw(ArgumentError("GLB exceeds its 32-bit length field"))
    word(n) = write(io, htol(UInt32(n)))
    function chunk(kind, bytes, padding, padbyte)
        word(length(bytes)+padding)
        word(kind)
        write(io, bytes)
        write(io, fill(padbyte, padding))
    end
    word(GLB_MAGIC)
    word(2)
    word(total)
    chunk(GLB_JSON, json, json_padding, 0x20)
    isempty(binary) || chunk(GLB_BIN, binary, bin_padding, 0x00)
    for (kind, bytes) in extra
        chunk(kind, bytes, 0, 0x00)
    end
    return nothing
end

"""Encode an already validated asset as a self-contained glTF or GLB document."""
function write_gltf(io, asset::GLTFAsset, format::Symbol; allow_loss=false, limits=MeshLimits())
    gltf_binary_budget(asset, limits)
    container_json_check(asset.document, get(asset.document, "extensionsUsed", ()))
    for (bytes, mime) in zip(asset.images, asset.image_mimes)
        container_image_mime(bytes) == mime || throw(ArgumentError("glTF image bytes disagree with their MIME type"))
    end
    doc = container_output_document(asset)
    if format === :glb
        binary = glb_pack!(doc, asset)
        write_glb(io, doc, binary, asset.extra_chunks)
    elseif format === :gltf
        allow_loss || isempty(asset.extra_chunks) || throw(ArgumentError("GLB custom chunks require a GLB destination or allow_loss=true"))
        for (i, record) in enumerate(get(doc, "buffers", []))
            record["uri"] = container_data_uri("application/octet-stream", asset.buffers[i])
            record["byteLength"] = length(asset.buffers[i])
        end
        for (i, record) in enumerate(get(doc, "images", []))
            bytes, mime = asset.images[i], asset.image_mimes[i]
            if !container_image_stored(asset, record, bytes)
                delete!(record, "bufferView")
                record["uri"] = container_data_uri(mime, bytes)
            end
            record["mimeType"] = mime
        end
        JSON.print(io, doc)
    else
        throw(ArgumentError("unsupported glTF encoding $format"))
    end
    return nothing
end
