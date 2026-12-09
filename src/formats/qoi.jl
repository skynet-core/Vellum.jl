# ---------- QOI ----------
# Channel deltas wrap in UInt8. Conversion to Image normalizes linear
# input to encoded sRGB and premultiplies alpha.

"""
    QOI_SIGNATURE

QOI file signature.
"""
const QOI_SIGNATURE = "qoif"

"""
    QoiColorspace

The transfer tag of a QOI file. `sRBG` marks encoded sRGB colors and `Linear`
marks linear RGB colors. Alpha remains linear under either tag.
"""
@enum QoiColorspace begin
    sRBG
    Linear
end

"""
    Qoi

Hold straight RGBA pixels in row-major order with four bytes per pixel.
`channels` preserves the file's RGB or RGBA header tag. The constructor retains
`data` by reference. `encodeQOI` and `newImage` validate the payload length.
"""
struct Qoi
    width::Int
    height::Int
    channels::Int
    colorspace::QoiColorspace
    data::Vector{UInt8}
end

"""
    QOI_INDEX_LEN

Number of slots in the QOI color table.
"""
const QOI_INDEX_LEN = 64
"""
    QOI_OP_RGB

Full RGB chunk tag. The previous alpha is retained.
"""
const QOI_OP_RGB = 0xfe
"""
    QOI_OP_RGBA

Full RGBA chunk tag.
"""
const QOI_OP_RGBA = 0xff
"""
    QOI_OP_MASK2

Mask for the upper two bits of a QOI chunk tag.
"""
const QOI_OP_MASK2 = 0xc0
"""
    QOI_OP_INDEX

Tag for a cached color with its slot in the low six bits.
"""
const QOI_OP_INDEX = 0x00
"""
    QOI_OP_DIFF

Tag for three two-bit RGB differences.
"""
const QOI_OP_DIFF = 0x40
"""
    QOI_OP_LUMA

Tag for a two-byte RGB difference based on the green delta.
"""
const QOI_OP_LUMA = 0x80
"""
    QOI_OP_RUN

Tag for a one-based run of the preceding pixel.
"""
const QOI_OP_RUN = 0xc0
"""
    QOI_MAX_RUN

Longest pixel run permitted in one QOI chunk.
"""
const QOI_MAX_RUN = 62
"""
    QOI_HEADER_BYTES

Length in bytes of the QOI file header.
"""
const QOI_HEADER_BYTES = 14
"""
    QOI_END_MARKER

Eight bytes that terminate a QOI stream after its final pixel chunk.
"""
const QOI_END_MARKER = (0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x01)

"""
    wrap8(v::Int)

Reduce an integer modulo 256 for QOI channel delta arithmetic.
"""
wrap8(v::Int) = UInt8(v & 0xff)

"""
    qoiHash(r::UInt8, g::UInt8, b::UInt8, a::UInt8)

Return the zero-based color-table slot for straight RGBA.
"""
function qoiHash(r::UInt8, g::UInt8, b::UInt8, a::UInt8)
    return (Int(r) * 3 + Int(g) * 5 + Int(b) * 7 + Int(a) * 11) % QOI_INDEX_LEN
end

"""
    srgbToLinear(value::UInt8) -> UInt8

Decode an sRGB byte with Float32 arithmetic and round to the nearest linear byte.
Round ties away from zero.
"""
function srgbToLinear(value::UInt8)
    c = Float32(Int(value)) / Float32(255)
    linear = if c <= Float32(0.04045)
        c / Float32(12.92)
    else
        ((c + Float32(0.055)) / Float32(1.055)) ^ Float32(2.4)
    end
    return UInt8(roundHalfAway(linear * Float32(255)))
end

"""
    qoi_pixel_count(width::Int, height::Int) -> Int

Check positive dimensions and ensure both the QOI pixel count and the native
array length for four bytes per pixel fit before multiplying.
"""
function qoi_pixel_count(width::Int,height::Int)
    limit = min(Int64(0xffffffff),typemax(Int) ÷ 4)
    width > 0 && height > 0 && width <= limit ÷ height ||
        throw(ArgumentError("invalid QOI pixel count"))
    return width * height
end

"""
    qoi_data_pixels(qoi::Qoi) -> Int

Return the validated pixel count for a raw QOI object's straight RGBA bytes.
Reject invalid dimensions or an input buffer with a different length.
"""
function qoi_data_pixels(qoi::Qoi)
    pixels = qoi_pixel_count(qoi.width,qoi.height)
    length(qoi.data) == 4pixels || throw(ArgumentError("invalid QOI pixel data length"))
    return pixels
end

"""
    newImage(qoi::Qoi) -> Image

Copy the straight RGBA source into an encoded-sRGB premultiplied image.
Convert linear RGB to sRGB before premultiplying and preserve the alpha channel.
"""
function newImage(qoi::Qoi)
    pixels = qoi_data_pixels(qoi)
    image = newImage(qoi.width, qoi.height)
    d = image.data
    s = qoi.data
    for i in 0:(pixels - 1)
        o = 4 * i
        r = s[o + 1]
        g = s[o + 2]
        b = s[o + 3]
        a = s[o + 4]
        if qoi.colorspace === Linear
            r = round(UInt8,255 * ImageStorage.encode_srgb(Float64(r)/255))
            g = round(UInt8,255 * ImageStorage.encode_srgb(Float64(g)/255))
            b = round(UInt8,255 * ImageStorage.encode_srgb(Float64(b)/255))
        end
        p = rgbx(ColorRGBA(r, g, b, a))
        d[o + 1] = p.r
        d[o + 2] = p.g
        d[o + 3] = p.b
        d[o + 4] = p.a
    end
    return image
end

"""
    decodeQOI(data::Vector{UInt8}) -> Qoi

Decode a complete QOI file into owned straight RGBA bytes. Reject a malformed
header, truncated chunk, invalid end marker or incorrect pixel count with
`ArgumentError`. The available chunks bound the output allocation.
"""
function decodeQOI(data::Vector{UInt8})
    last_chunk = length(data) - length(QOI_END_MARKER)
    last_chunk > QOI_HEADER_BYTES || throw(ArgumentError("missing QOI pixel data"))
    width,height = decodeQOIDimensions(data)
    channels = Int(data[13])
    colorspace = Int(data[14])
    (channels in (3, 4) && colorspace in (0, 1)) || throw(ArgumentError("Invalid QOI header"))
    pixels = qoi_pixel_count(width,height)
    cld(pixels,QOI_MAX_RUN) <= last_chunk - QOI_HEADER_BYTES ||
        throw(ArgumentError("QOI stream is too short for its dimensions"))
    all(i -> data[last_chunk+i] == QOI_END_MARKER[i],eachindex(QOI_END_MARKER)) ||
        throw(ArgumentError("Invalid QOI padding"))

    s = Vector{UInt8}(undef,4pixels)

    index = fill((0x00,0x00,0x00,0x00),QOI_INDEX_LEN)
    p = QOI_HEADER_BYTES + 1
    run = 0
    r = UInt8(0); g = UInt8(0); b = UInt8(0); a = UInt8(255)

    # Each chunk checks the bytes it consumes before indexing, and the output
    # offsets span exactly the allocated straight RGBA payload.
    @inbounds for dst in 0:(pixels - 1)
        if run > 0
            run -= 1
        else
            p <= last_chunk || throw(ArgumentError("Underrun of QOI decoder"))
            b0 = data[p]
            p += 1
            if b0 == QOI_OP_RGB
                p + 2 <= last_chunk || throw(ArgumentError("Truncated QOI RGB chunk"))
                r = data[p]
                g = data[p + 1]
                b = data[p + 2]
                p += 3
            elseif b0 == QOI_OP_RGBA
                p + 3 <= last_chunk || throw(ArgumentError("Truncated QOI RGBA chunk"))
                r = data[p]
                g = data[p + 1]
                b = data[p + 2]
                a = data[p + 3]
                p += 4
            else
                op = b0 & QOI_OP_MASK2
                if op == QOI_OP_INDEX
                    entry = index[Int(b0) + 1]
                    r, g, b, a = entry
                elseif op == QOI_OP_DIFF
                    r += wrap8((Int(b0 >> 4) & 0x03) - 2)
                    g += wrap8((Int(b0 >> 2) & 0x03) - 2)
                    b += wrap8(Int(b0 & 0x03) - 2)
                elseif op == QOI_OP_LUMA
                    p <= last_chunk || throw(ArgumentError("Truncated QOI luma chunk"))
                    b1 = data[p]
                    vg = (Int(b0 & 0x3f) - 32)
                    r += wrap8(vg - 8 + Int((b1 >> 4) & 0x0f))
                    g += wrap8(vg)
                    b += wrap8(vg - 8 + Int(b1 & 0x0f))
                    p += 1
                elseif op == QOI_OP_RUN
                    run = Int(b0 & 0x3f)
                end
            end
            index[qoiHash(r, g, b, a) + 1] = (r, g, b, a)
        end
        o = 4 * dst
        s[o + 1] = r
        s[o + 2] = g
        s[o + 3] = b
        s[o + 4] = a
    end

    run == 0 && p == last_chunk + 1 || throw(ArgumentError("Invalid QOI pixel count"))

    return Qoi(width,height,channels,QoiColorspace(colorspace),s)
end

"""
    decodeQOIDimensions(data::Vector{UInt8}) -> Tuple{Int,Int}

Read the width and height in pixels from the first 12 bytes. Reject a wrong
signature, a shortened prefix or dimensions outside the native integer range.
"""
function decodeQOIDimensions(data::Vector{UInt8})
    length(data) < 12 && throw(ArgumentError("Invalid QOI header"))
    String(data[1:4]) != QOI_SIGNATURE && throw(ArgumentError("Invalid QOI header"))
    # The two unsigned fields start at offsets 5 and 9 after the signature.
    be32(i) = (UInt32(data[i]) << 24) | (UInt32(data[i + 1]) << 16) |
        (UInt32(data[i + 2]) << 8) | UInt32(data[i + 3])
    width,height = be32(5),be32(9)
    0 < width <= typemax(Int) && 0 < height <= typemax(Int) ||
        throw(ArgumentError("Invalid QOI dimensions"))
    return Int(width),Int(height)
end

"""
    encodeQOI(qoi::Qoi) -> String

Encode straight RGBA pixels as QOI bytes in a binary string. Reject invalid
dimensions, pixel data length or channel metadata with `ArgumentError`.
"""
function encodeQOI(qoi::Qoi)
    pixels = qoi_data_pixels(qoi)
    qoi.channels in (3,4) || throw(ArgumentError("Invalid QOI channel count"))
    out = Vector{UInt8}()
    append!(out, codeunits(QOI_SIGNATURE))
    # Truncate each shifted dimension to the byte written to the header.
    pushbe32(v::Int) = push!(out, UInt8((v >> 24) & 0xff),
        UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff))
    pushbe32(qoi.width)
    pushbe32(qoi.height)
    push!(out, UInt8(qoi.channels))
    push!(out, UInt8(qoi.colorspace))

    s = qoi.data
    index = fill((0x00,0x00,0x00,0x00),QOI_INDEX_LEN)
    run = 0
    pr = UInt8(0); pg = UInt8(0); pb = UInt8(0); pa = UInt8(255)

    for off in 0:(pixels - 1)
        o = 4 * off
        r = s[o + 1]
        g = s[o + 2]
        b = s[o + 3]
        a = s[o + 4]
        if r == pr && g == pg && b == pb && a == pa
            run += 1
            if run == QOI_MAX_RUN || off == pixels - 1
                push!(out, UInt8(QOI_OP_RUN | (run - 1)))
                run = 0
            end
        else
            if run > 0
                push!(out, UInt8(QOI_OP_RUN | (run - 1)))
                run = 0
            end
            i = qoiHash(r, g, b, a)
            if index[i + 1] == (r, g, b, a)
                push!(out, UInt8(QOI_OP_INDEX | i))
            else
                index[i + 1] = (r, g, b, a)
                if a == pa
                    vr = Int(r) - Int(pr)
                    vg = Int(g) - Int(pg)
                    vb = Int(b) - Int(pb)
                    vgr = vr - vg
                    vgb = vb - vg
                    if (vr > -3) && (vr < 2) && (vg > -3) && (vg < 2) &&
                        (vb > -3) && (vb < 2)
                        push!(out, UInt8(QOI_OP_DIFF | ((vr + 2) << 4) |
                            ((vg + 2) << 2) | (vb + 2)))
                    elseif vgr > -9 && vgr < 8 && vg > -33 && vg < 32 &&
                        vgb > -9 && vgb < 8
                        push!(out, UInt8(QOI_OP_LUMA | (vg + 32)))
                        push!(out, UInt8(((vgr + 8) << 4) | (vgb + 8)))
                    else
                        push!(out, UInt8(QOI_OP_RGB), r, g, b)
                    end
                else
                    push!(out, UInt8(QOI_OP_RGBA), r, g, b, a)
                end
            end
            pr, pg, pb, pa = r, g, b, a
        end
    end

    append!(out,QOI_END_MARKER)
    return String(out)
end

"""
    encodeQOI(image::Image) -> String

Encode an Image's premultiplied bytes as straight RGBA using the declared
sRGB QOI tag. The result is a binary string.
"""
function encodeQOI(image::Image)
    qoi = Qoi(image.width, image.height, 4, sRBG,
        Vector{UInt8}(undef, length(image.data)))
    d = image.data
    s = qoi.data
    for k in 0:(image.width * image.height - 1)
        i = 4 * k
        c = toStraightAlpha(
            ColorRGBX(d[i + 1], d[i + 2], d[i + 3], d[i + 4]))
        s[i + 1] = c.r
        s[i + 2] = c.g
        s[i + 3] = c.b
        s[i + 4] = c.a
    end
    return encodeQOI(qoi)
end
