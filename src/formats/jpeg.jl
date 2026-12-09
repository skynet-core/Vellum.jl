# ---------- JPEG ----------
# JpegTurbo decodes pixel data. The dimensions scanner reads frame markers
# and applies the width/height swap for Exif orientations 5 through 8.

"""
    JPEG_START_OF_IMAGE

Two-byte JPEG start-of-image signature.
"""
const JPEG_START_OF_IMAGE = (0xff, 0xd8)

"""
    _JPEGTURBO_PKGID

Package identity of the lazy JPEG encoder and decoder provider.
"""
const _JPEGTURBO_PKGID = Base.PkgId(
    Base.UUID("b835a17e-a41a-41e7-81f0-2f016b05efe0"), "JpegTurbo")

"""
    _requireJpegTurbo()

Load the packaged JpegTurbo dependency on first use.
"""
_requireJpegTurbo() = Base.require(_JPEGTURBO_PKGID)

"""
    decodeJPEG(data::Vector{UInt8})

Decode 8-bit gray or RGB JPEG bytes to owned opaque premultiplied pixels.
The image uses the stored scan orientation. Invalid input raises `ArgumentError`.
"""
function decodeJPEG(data::Vector{UInt8})
    m = _requireJpegTurbo()
    # Pre-declare: this build loses locals first assigned inside a try block.
    pixels = nothing
    try
        pixels = Base.invokelatest(() -> m.jpeg_decode(data))
    catch
        throw(ArgumentError("Invalid JPEG, unable to load"))
    end
    # JpegTurbo returns `permutedims(out, (2, 1))` of the (width, height)
    # decode: a (height, width) view with pixels[row, col].
    h = size(pixels, 1)
    w = size(pixels, 2)
    image = newImage(w, h)
    Base.invokelatest(_decodeJPEGPixels!, image, pixels, w, h)
    return image
end

"""
    _decodeJPEGPixels!(image::Image, pixels, w::Int, h::Int)

Write the provider's row-by-column matrix to `image` as opaque RGBA8.
Replicate gray values across RGB. The caller supplies the matching extent.
"""
function _decodeJPEGPixels!(image::Image, pixels, w::Int, h::Int)
    d = image.data
    for y in 1:h
        for x in 1:w
            c = pixels[y, x]
            if isdefined(c, :val)
                r = UInt8(round(Float64(c.val) * 255))
                g = r
                b = r
            else
                r = UInt8(round(Float64(c.r) * 255))
                g = isdefined(c, :g) ? UInt8(round(Float64(c.g) * 255)) : r
                b = isdefined(c, :b) ? UInt8(round(Float64(c.b) * 255)) : g
            end
            o = 4 * ((y - 1) * w + (x - 1))
            d[o + 1] = r
            d[o + 2] = g
            d[o + 3] = b
            d[o + 4] = 0xff
        end
    end
    return nothing
end


"""
    _JPEG_MAX_MARKER_RESYNC

Maximum padding and stuffed bytes a legacy dimensions scan skips at one marker.
"""
const _JPEG_MAX_MARKER_RESYNC = 64

"""
    _jpegFail(reason::String="unable to load")

Raise an `ArgumentError` for an invalid JPEG and the observed reason.
"""
function _jpegFail(reason::String = "unable to load")
    throw(ArgumentError("Invalid JPEG, $(reason)"))
end

"""
    _jpegReadMarker(data::Vector{UInt8}, pos::Int)

Find the next marker and return its ID and the cursor after the ID.
Bound non-marker scanning and reject a truncated marker.
"""
function _jpegReadMarker(data::Vector{UInt8}, pos::Int)
    n = length(data)
    skipped = 0
    while true
        pos > n && _jpegFail("missing marker")
        marker = Int(data[pos])
        if marker != 0xff
            skipped += 1
            skipped > _JPEG_MAX_MARKER_RESYNC && _jpegFail("invalid chunk marker")
            pos += 1
            continue
        end
        while pos + 1 <= n && Int(data[pos + 1]) == 0xff
            pos += 1
        end
        pos + 1 > n && _jpegFail("missing marker id")
        pos += 1
        id = Int(data[pos])
        pos += 1
        if id == 0
            skipped += 1
            skipped > _JPEG_MAX_MARKER_RESYNC && _jpegFail("invalid chunk marker")
            continue
        end
        return id, pos
    end
end

"""
    _jpegSkipChunk(data::Vector{UInt8}, pos::Int)

Read a big-endian marker length at `pos`. Check its extent and return the
first byte after the segment.
"""
function _jpegSkipChunk(data::Vector{UInt8}, pos::Int)
    n = length(data)
    pos + 1 > n && _jpegFail()
    lenField = (Int(data[pos]) << 8) | Int(data[pos + 1])
    2 <= lenField <= n-pos+1 || _jpegFail()
    return pos + lenField
end

"""
    _jpegDHT(data::Vector{UInt8}, pos::Int)

Validate the Huffman table records and return the cursor after the segment.
Reject invalid selector IDs, counts and truncated records.
"""
function _jpegDHT(data::Vector{UInt8}, pos::Int)
    n = length(data)
    pos + 1 > n && _jpegFail()
    lenField = (Int(data[pos]) << 8) | Int(data[pos + 1])
    len = lenField - 2
    p = pos + 2
    while len > 0
        p > n && _jpegFail()
        info = Int(data[p])
        p += 1
        tableId = info & 15
        tableCurrent = info >> 4
        (tableCurrent > 1 || tableId > 3) && _jpegFail()
        numSymbols = 0
        for i in 1:16
            p > n && _jpegFail()
            numSymbols += Int(data[p])
            p += 1
        end
        numSymbols > 256 && _jpegFail()
        len -= 17
        p + numSymbols - 1 > n && _jpegFail()
        p += numSymbols
        len -= numSymbols
    end
    len != 0 && _jpegFail()
    return pos + lenField
end

"""
    _jpegExifOrientation(data::Vector{UInt8}, pos::Int)

Read an inline SHORT orientation tag in the APP1 segment's TIFF byte order.
Return zero for an absent orientation. `pos` points to the segment length.
"""
function _jpegExifOrientation(data::Vector{UInt8}, pos::Int)
    chunkEnd = _jpegSkipChunk(data,pos)
    p = pos + 2

    be16(q::Int) = (Int(data[q]) << 8) | Int(data[q + 1])
    rd16(le::Bool, q::Int) = le ? (Int(data[q]) | (Int(data[q + 1]) << 8)) : be16(q)
    rd32(le::Bool, q::Int) = le ?
        (Int(data[q]) | (Int(data[q + 1]) << 8) | (Int(data[q + 2]) << 16) |
            (Int(data[q + 3]) << 24)) :
        ((Int(data[q]) << 24) | (Int(data[q + 1]) << 16) |
            (Int(data[q + 2]) << 8) | Int(data[q + 3]))

    p + 6 > chunkEnd && return 0
    exifHeader = String(data[p:(p + 5)])
    p += 6
    if exifHeader != "Exif\0\0"
        return 0
    end

    p + 8 > chunkEnd && _jpegFail()
    tiffHeader = be16(p)
    p += 2
    littleEndian = if tiffHeader == 0x4d4d
        false
    elseif tiffHeader == 0x4949
        true
    else
        return 0
    end

    rd16(littleEndian, p) != 0x002a && return 0
    p += 2

    offsetToFirstIFD = rd32(littleEndian, p)
    p += 4
    offsetToFirstIFD < 8 && return 0
    p + offsetToFirstIFD - 8 > chunkEnd && return 0
    p += offsetToFirstIFD - 8

    p + 2 > chunkEnd && return 0
    numTags = rd16(littleEndian, p)
    p += 2

    orientation = 0
    for i in 0:(numTags - 1)
        p + 12 > chunkEnd && return orientation
        tagNumber = rd16(littleEndian, p)
        if tagNumber == 0x0112
            rd16(littleEndian,p+2) == 3 && rd32(littleEndian,p+4) == 1 || return 0
            orientation = rd16(littleEndian,p+8)
        end
        p += 12
    end

    return orientation
end

"""
    decodeJPEGDimensions(data::Vector{UInt8})

Scan to the baseline or progressive frame header and return display
dimensions `(width, height)` after applying Exif orientation. The scan
requires no pixel decoder.
"""
function decodeJPEGDimensions(data::Vector{UInt8})
    orientation = 0
    imageWidth = 0
    imageHeight = 0
    pos = 1
    n = length(data)
    be16(q::Int) = (Int(data[q]) << 8) | Int(data[q + 1])

    while true
        (id, pos) = _jpegReadMarker(data, pos)

        if id == 0xd8
            # SOI
            continue
        elseif id == 0xc0 || id == 0xc2
            # SOF0 / SOF2: len (2), precision (1), height (2), width (2).
            pos + 6 > n && _jpegFail()
            imageHeight = be16(pos + 3)
            imageWidth = be16(pos + 5)
            break
        elseif id == 0xc1
            _jpegFail("unsupported extended sequential DCT format")
        elseif id in (0xd0, 0xd1, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7)
            # Restart markers carry no length.
            continue
        elseif id == 0xe1
            # Exif/APP1
            value = _jpegExifOrientation(data, pos)
            iszero(value) || (orientation = value)
            pos = _jpegSkipChunk(data, pos)
        elseif id == 0xc4
            pos = _jpegDHT(data, pos)
        elseif id in (0xdb, 0xdc, 0xdd, 0xe0) ||
            (0xe2 <= id <= 0xef) || id == 0xfe
            # DQT / DNL / APP0 / APP2-15 / COM: length-prefixed, skipped.
            pos = _jpegSkipChunk(data, pos)
        else
            _jpegFail("invalid chunk $(
                _upperHex4(id))")
        end
    end

    if orientation in (5, 6, 7, 8)
        return (imageHeight, imageWidth)
    elseif orientation in (0, 1, 2, 3, 4)
        return (imageWidth, imageHeight)
    else
        _jpegFail("invalid orientation")
    end
end

# ---- encode (baseline JFIF) ----

"""
    _JPEG_MAX_DIMENSION

Largest dimension in pixels accepted by the native JPEG encoder.
"""
const _JPEG_MAX_DIMENSION = 65500

"""
    _jpegComposite(p8::Int, b8::Int, a8::Int)

Composite one premultiplied channel over an opaque background, rounding
the result to the closest 8-bit level.
"""
function _jpegComposite(p8::Int, b8::Int, a8::Int)
    v = (p8 * 255 + b8 * (255 - a8) + 127) ÷ 255
    return clamp(v, 0, 255)
end

"""
    _encodeJPEGMatrix!(out::Matrix{C}, d::Vector{UInt8}, w::Int, h::Int, br::Int, bg::Int, bb::Int) where {C}

Composite premultiplied bytes against the 8-bit background and write them
as a straight color matrix with `h` rows and `w` columns.
"""
function _encodeJPEGMatrix!(out::Matrix{C}, d::Vector{UInt8}, w::Int, h::Int,
    br::Int, bg::Int, bb::Int) where {C}
    T = C.parameters[1]
    for y in 1:h
        row = 4 * (y - 1) * w
        for x in 1:w
            i = row + 4 * (x - 1)
            a = Int(d[i + 4])
            out[y, x] = C(
                T(_jpegComposite(Int(d[i + 1]), br, a) / 255),
                T(_jpegComposite(Int(d[i + 2]), bg, a) / 255),
                T(_jpegComposite(Int(d[i + 3]), bb, a) / 255))
        end
    end
    return nothing
end

"""
    encodeJPEG(image::Image; quality=92, background=rgb(255,255,255))

Composite over `background` and encode baseline JFIF at 72 dpi. `quality`
is 1 through 100 and both dimensions are at most 65,500 pixels. Invalid
quality or extent raises `ArgumentError`.
"""
function encodeJPEG(image::Image; quality::Int = 92,
    background::ColorRGB = rgb(255, 255, 255))
    m = _requireJpegTurbo()
    CT = _requireColorTypes()
    (1 <= quality <= 100) ||
        throw(ArgumentError("JPEG quality must be 1..100"))
    (image.width <= _JPEG_MAX_DIMENSION &&
        image.height <= _JPEG_MAX_DIMENSION) ||
        throw(ArgumentError("JPEG dimension exceeds 65500"))
    w = image.width
    h = image.height
    # Provider matrix: ImageCore `[row=y, col=x]`, N0f8 values exact.
    mat = Base.invokelatest(() -> Matrix{CT.RGB{CT.N0f8}}(undef, h, w))
    Base.invokelatest(_encodeJPEGMatrix!, mat, image.data, w, h,
        Int(background.r), Int(background.g), Int(background.b))
    return Base.invokelatest(() -> m.jpeg_encode(mat; quality = quality,
        density_unit = 1, X_density = 72, Y_density = 72))
end
