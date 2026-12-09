"""Classic TIFF page metadata and validated strip layout in encoded order."""
struct TiffPage
    header::ImageHeader
    little_endian::Bool
    compression::Int
    white_is_zero::Bool
    samples::Int
    rows_per_strip::Int
    offsets::Vector{Int}
    lengths::Vector{Int}
end

"""Read an unsigned TIFF field in file byte order."""
function tiff_uint(data, start, width, little)
    value = Int64(0)
    for i in 0:width-1
        index = little ? start+width-1-i : start+i
        value = (value << 8) | data[index]
    end
    return value
end

"""Read the main IFD chain within a shared metadata and page budget."""
function tiff_pages(io, limits, cancelled; page=nothing)
    start = position(io)
    used = Ref(0)
    try
        seekend(io)
        size = position(io)-start
        function take(offset, count)
            0 <= offset <= size && 0 <= count <= size-offset ||
                fail(:invalid_input,"TIFF directory or field exceeds the file")
            seek(io,start+offset)
            return take_header(io,Int(count),used,limits,cancelled)
        end
        signature = take(0,8)
        little = signature[1:2] == UInt8[0x49,0x49]
        little || signature[1:2] == UInt8[0x4d,0x4d] || fail(:invalid_input,"invalid TIFF byte order")
        tiff_uint(signature,3,2,little) == 42 || fail(:unsupported,"only classic TIFF is supported")
        offset = tiff_uint(signature,5,4,little)
        seen = Set{Int64}()
        headers = ImageHeader[]
        while offset != 0
            offset >= 8 && !(offset in seen) || fail(:invalid_input,"invalid or cyclic TIFF directory")
            length(seen) < limits.frames || fail(:resource_limit,"TIFF page limit exceeded")
            push!(seen,offset)
            entries = tiff_uint(take(offset,2),1,2,little)
            entries > 0 || fail(:invalid_input,"empty TIFF directory")
            directory = take(offset+2,12entries+4)
            if page === nothing || length(seen) == page
                layout = tiff_layout(directory,entries,little,size,take,limits)
                page === nothing || return layout
                push!(headers,layout.header)
            end
            offset = tiff_uint(directory,12entries+1,4,little)
        end
        isempty(seen) && fail(:invalid_input,"TIFF contains no directory")
        page === nothing || fail(:invalid_input,"TIFF page index out of range")
        return headers
    finally
        seek(io,start)
    end
end

"""Interpret one directory and validate the complete strip table before allocating pixels."""
function tiff_layout(directory, entries, little, size, take, limits)
    tags = Dict{Int,Int}()
    for i in 1:12:12entries
        tag = Int(tiff_uint(directory,i,2,little))
        haskey(tags,tag) && fail(:invalid_input,"duplicate TIFF tag")
        tags[tag] = i
    end
    function values(tag, count)
        i = get(tags,tag,0)
        i != 0 || fail(:invalid_input,"missing TIFF tag $tag")
        type = tiff_uint(directory,i+2,2,little)
        type in (3,4) || fail(:unsupported,"unsupported TIFF field type for tag $tag")
        tiff_uint(directory,i+4,4,little) == count || fail(:invalid_input,"wrong TIFF field count for tag $tag")
        field_bytes = type == 3 ? 2 : 4
        if count <= 4 ÷ field_bytes
            return [tiff_uint(directory,i+8+j*field_bytes,field_bytes,little) for j in 0:count-1]
        end
        count <= typemax(Int) ÷ field_bytes || fail(:resource_limit,"TIFF field is too large")
        bytes = take(tiff_uint(directory,i+8,4,little),count*field_bytes)
        return [tiff_uint(bytes,j,field_bytes,little) for j in 1:field_bytes:length(bytes)]
    end
    scalar(tag, default) = haskey(tags,tag) ? only(values(tag,1)) : default

    width,height = scalar(256,0),scalar(257,0)
    check_size(width,height,limits)
    compression, photo = scalar(259,1), scalar(262,-1)
    compression in (1,32773) || fail(:unsupported,"unsupported TIFF compression")
    photo in (0,1,2) || fail(:unsupported,"unsupported TIFF color interpretation")
    any(tag -> haskey(tags,tag),(322,323,324,325)) &&
        fail(:unsupported,"tiled TIFF requires a different provider")
    any(tag -> haskey(tags,tag),(301,318,319,34675)) &&
        fail(:unsupported,"TIFF color calibration requires a color-aware provider")
    scalar(284,1) == 1 && scalar(266,1) == 1 && scalar(317,1) == 1 ||
        fail(:unsupported,"unsupported TIFF sample layout or predictor")
    base = photo == 2 ? 3 : 1
    samples = scalar(277,1)
    samples in (base,base+1) || fail(:unsupported,"unsupported TIFF sample count")
    bits = values(258,samples)
    depth = first(bits)
    depth in (8,16) && all(==(depth),bits) || fail(:unsupported,"unsupported TIFF bit depth")
    !haskey(tags,339) || all(==(1),values(339,samples)) ||
        fail(:unsupported,"TIFF samples must be unsigned integers")
    alpha = :none
    if samples != base
        extra = scalar(338,0)
        extra in (1,2) || fail(:unsupported,"TIFF alpha must be explicitly declared")
        extra == 1 && photo == 0 && fail(:unsupported,"associated alpha with white-is-zero TIFF is unsupported")
        alpha = extra == 1 ? :premultiplied : :straight
    end
    orientation = scalar(274,1)
    orientation in 1:8 || fail(:invalid_input,"invalid TIFF orientation")
    rows = scalar(278,height)
    rows > 0 || fail(:invalid_input,"TIFF rows per strip must be positive")
    rows = min(rows,height)
    strips = cld(height,rows)
    offsets,lengths = values(273,strips),values(279,strips)
    row_bytes = Int128(width)*samples*(depth ÷ 8)
    for (index,(offset,count)) in enumerate(zip(offsets,lengths))
        8 <= offset <= size && 0 < count <= size-offset ||
            fail(:invalid_input,"TIFF strip exceeds the file")
        max(offset,count) <= typemax(Int) || fail(:resource_limit,"TIFF strip extent exceeds machine size")
        strip_rows = min(rows,height-(index-1)*rows)
        compression == 1 && count != strip_rows*row_bytes &&
            fail(:invalid_input,"incorrect uncompressed TIFF strip size")
    end
    channels = base == 3 ? (alpha === :none ? :rgb : :rgba) : (alpha === :none ? :gray : :gray_alpha)
    header = ImageHeader(Int(width),Int(height),:tiff,channels,Int(depth),alpha,:srgb,:assumed,Int(orientation))
    return TiffPage(header,little,Int(compression),photo == 0,Int(samples),Int(rows),Int.(offsets),Int.(lengths))
end

"""Expand a PackBits strip into exactly the validated row extent."""
function tiff_packbits(source, count, cancelled)
    out = Vector{UInt8}(undef,count)
    src = dst = 1
    packets = 0
    while src <= length(source)
        packets % 4096 == 0 && check_cancel(cancelled)
        packets += 1
        control = Int(source[src])
        src += 1
        control == 128 && continue
        n = control < 128 ? control+1 : 257-control
        n <= count-dst+1 || fail(:invalid_input,"TIFF PackBits strip overrun")
        if control < 128
            n <= length(source)-src+1 || fail(:invalid_input,"truncated TIFF PackBits literal")
            copyto!(out,dst,source,src,n)
            src += n
        else
            src <= length(source) || fail(:invalid_input,"truncated TIFF PackBits run")
            fill!(@view(out[dst:dst+n-1]),source[src])
            src += 1
        end
        dst += n
    end
    dst == count+1 || fail(:invalid_input,"short TIFF PackBits strip")
    return out
end

"""Decode one validated page to an owned premultiplied RGBA8 image."""
function tiff_raster(read_strip, page::TiffPage, limits, cancelled)
    h = page.header
    bytes = check_size(h.width,h.height,limits)
    # Sixteen-bit RGBA strips may be twice the size of their RGBA8 output.
    sample_bytes = h.bit_depth ÷ 8
    row_bytes = Int128(h.width)*page.samples*sample_bytes
    scratch = page.compression == 1 ? 0 : row_bytes*page.rows_per_strip
    orientation_copy = h.orientation == 1 ? 0 : bytes
    bytes + max(scratch,orientation_copy) <= limits.decoded_bytes ||
        fail(:resource_limit,"TIFF decoded byte limit includes strip scratch and orientation")
    row_bytes*page.rows_per_strip <= typemax(Int) || fail(:resource_limit,"TIFF strip extent exceeds machine size")

    image = Vellum.Image(h.width,h.height)
    max_sample = sample_bytes == 1 ? 255 : 65535
    quantize(v) = UInt8((255v + max_sample÷2) ÷ max_sample)
    dest = 1
    for (strip,(offset,encoded_count)) in enumerate(zip(page.offsets,page.lengths))
        check_cancel(cancelled)
        rows = min(page.rows_per_strip,h.height-(strip-1)*page.rows_per_strip)
        count = Int(row_bytes*rows)
        source = read_strip(offset,encoded_count)
        if page.compression == 32773
            source = tiff_packbits(source,count,cancelled)
        end
        sample(i) = tiff_uint(source,i,sample_bytes,page.little_endian)
        for i in 1:(page.samples*sample_bytes):count
            (dest-1) % 16384 == 0 && check_cancel(cancelled)
            rgb = if h.channels in (:gray,:gray_alpha)
                value = sample(i)
                level = page.white_is_zero ? max_sample-value : value
                (level,level,level)
            else
                (sample(i),sample(i+sample_bytes),sample(i+2sample_bytes))
            end
            alpha = h.alpha === :none ? max_sample : sample(i+(page.samples-1)*sample_bytes)
            h.alpha === :premultiplied && maximum(rgb) > alpha &&
                fail(:invalid_input,"TIFF associated samples exceed alpha")
            r,g,b = map(quantize,rgb)
            a = quantize(alpha)
            color = h.alpha === :straight ? Vellum.rgbx(Vellum.rgba(r,g,b,a)) : Vellum.rgbx(r,g,b,a)
            image.data[dest],image.data[dest+1],image.data[dest+2],image.data[dest+3] = color.r,color.g,color.b,color.a
            dest += 4
        end
    end
    return image
end

"""Inspect the first TIFF directory through the still-image provider API."""
tiff_header(io,limits,cancelled) = tiff_pages(io,limits,cancelled;page=1).header

"""Decode the first TIFF directory through the still-image provider API."""
tiff_first(data,header,limits,cancelled) =
    tiff_raster((offset,n) -> view(data,offset+1:offset+n),
                tiff_pages(IOBuffer(data),limits,cancelled;page=1),limits,cancelled)

tiff_decode_page(data::Vector{UInt8},page,limits,cancelled) =
    decode_tiff_page(IOBuffer(data),page,limits,cancelled;
        read_strip=(offset,n) -> view(data,offset+1:offset+n),encoded_view=true)

"""Read one page under the same limits for owned bytes, a seekable stream or a file."""
function decode_tiff_page(io,page,limits,cancelled; read_strip,encoded_view=false)
    layout = tiff_pages(io,limits,cancelled;page)
    image = tiff_raster(read_strip,layout,limits,cancelled)
    result = finish_decode(image,layout.header,limits,cancelled)
    strip_buffer = encoded_view ? 0 : maximum(layout.lengths)
    return DecodedImage(result.buffer,result.source,merge(result.report,(encoded_buffer_bytes=strip_buffer,)))
end

function tiff_decode_page(io::IO,page,limits,cancelled)
    start = position(io)
    function read_strip(offset,n)
        seek(io,start+offset)
        strip = read(io,n)
        length(strip) == n || fail(:invalid_input,"short TIFF strip read")
        return strip
    end
    return decode_tiff_page(io,page,limits,cancelled;read_strip)
end
