# ---------- BMP ----------
# Rows align to four bytes, with negative heights denoting top-down images.
# Masked alpha is straight at the file boundary and premultiplied in storage.
# The encoder writes a 124-byte BITMAPV5HEADER.

"""
    BMP_SIGNATURE

Two-byte signature for a BMP file with its file header.
"""
const BMP_SIGNATURE = "BM"

"""
    _bmpFail(reason="unable to load")

Raise an `ArgumentError` for an invalid bitmap buffer.
"""
function _bmpFail(reason = "unable to load")
    throw(ArgumentError("Invalid BMP buffer, $(reason)"))
end

"""
    bmpMaskShift(color::UInt32, mask::UInt32)

Extract the low eight bits of the field selected by a channel mask.
"""
function bmpMaskShift(color::UInt32, mask::UInt32)
    return UInt8(Int((color & mask) >> trailing_zeros(mask)) & 0xff)
end

"""
    _decodeDIB(data::Vector{UInt8}; lpBitmapInfo=false)

Decode already admitted DIB bytes into owned premultiplied RGBA8 pixels.
Normalize bottom-up and top-down rows. The private clipboard convention
counts three external channel masks in the pixel offset.
"""
function _decodeDIB(data::Vector{UInt8}; lpBitmapInfo::Bool = false)
    length(data) >= 40 || _bmpFail()

    # BITMAPINFOHEADER (little-endian; 1-based offsets)
    le16(i::Int) = Int(data[i]) | (Int(data[i + 1]) << 8)
    le32(i::Int) = Int(data[i]) | (Int(data[i + 1]) << 8) |
        (Int(data[i + 2]) << 16) | (Int(data[i + 3]) << 24)
    ile32(i::Int) = let v = le32(i)
        if v >= (1 << 31)
            v - (1 << 32)
        else
            v
        end
    end
    headerSize = le32(1) & 0x7fffffff
    width = ile32(5)
    height = ile32(9)
    planes = le16(13)
    bits = le16(15)
    compression = le32(17) & 0x7fffffff
    colorPaletteSize = le32(33) & 0x7fffffff

    headerSize in (40, 108, 124) || _bmpFail()
    planes == 1 || _bmpFail()
    bits in (1, 4, 8, 24, 32) || throw(ArgumentError("Unsupported BMP bit count"))
    compression in (0, 3) || throw(ArgumentError("Unsupported BMP compression format"))

    redMask = 0x00ff0000
    greenMask = 0x0000ff00
    blueMask = 0x000000ff
    alphaMask = 0xff000000
    flipVert = false
    useAlpha = false

    if compression == 3
        length(data) >= 52 || _bmpFail()
        redMask = le32(41)
        greenMask = le32(45)
        blueMask = le32(49)
        (redMask == 0 || blueMask == 0 || greenMask == 0) && _bmpFail()
    end

    if headerSize > 40
        length(data) >= 56 || _bmpFail()
        alphaMask = le32(53)
        useAlpha = alphaMask != 0
    end

    (colorPaletteSize < 0 || colorPaletteSize > 256) && _bmpFail()
    if bits in (1, 4, 8) && colorPaletteSize == 0
        colorPaletteSize = 1 << bits
    end

    colorPalette = Vector{UInt8}(undef, 4 * colorPaletteSize)
    if colorPaletteSize > 0
        length(data) >= headerSize + colorPaletteSize * 4 || _bmpFail()
        offset = headerSize + 1
        for i in 0:(colorPaletteSize - 1)
            offset - 1 + 3 > length(data) - 2 && _bmpFail()
            colorPalette[4 * i + 1] = data[offset + 2] # r
            colorPalette[4 * i + 2] = data[offset + 1] # g
            colorPalette[4 * i + 3] = data[offset] # b
            colorPalette[4 * i + 4] = 0xff
            offset += 4
        end
    end

    if height < 0
        height = -height
        flipVert = true
    end

    image = newImage(width, height)
    d = image.data

    startOffset = headerSize + colorPaletteSize * 4
    if compression == 3 && (headerSize == 40 || lpBitmapInfo)
        startOffset += 12
    end

    # Pixel rows are stored bottom-up by default: file row y goes to image
    # row height - y - 1; the flipVertical below fixes top-down inputs.
    # `off` is the 1-based data index of the next pixel byte.
    off = startOffset + 1
    n = length(data)

    if bits == 1
        haveBits = 0
        colorBits = UInt8(0)
        for y in 0:(height - 1)
            haveBits = 0
            padding = (off - 1 - startOffset) % 4
            if padding > 0
                off += 4 - padding
            end
            for x in 0:(width - 1)
                if haveBits == 0
                    off > n && _bmpFail()
                    colorBits = data[off]
                    haveBits = 8
                    off += 1
                end
                rgba = if (colorBits & 0x80) == 0
                    (colorPalette[1], colorPalette[2], colorPalette[3])
                else
                    (colorPalette[5], colorPalette[6], colorPalette[7])
                end
                colorBits <<= 1
                haveBits -= 1
                i = 4 * ((height - y - 1) * width + x)
                d[i + 1] = rgba[1]
                d[i + 2] = rgba[2]
                d[i + 3] = rgba[3]
                d[i + 4] = 0xff
            end
        end
    elseif bits == 4
        haveBits = 0
        colorBits = UInt8(0)
        for y in 0:(height - 1)
            haveBits = 0
            padding = (off - 1 - startOffset) % 4
            if padding > 0
                off += 4 - padding
            end
            for x in 0:(width - 1)
                if haveBits == 0
                    off > n && _bmpFail()
                    colorBits = data[off]
                    haveBits = 8
                    off += 1
                end
                index = Int((colorBits & 0xf0) >> 4)
                index >= colorPaletteSize && _bmpFail()
                i4 = 4 * index
                colorBits <<= 4
                haveBits -= 4
                i = 4 * ((height - y - 1) * width + x)
                d[i + 1] = colorPalette[i4 + 1]
                d[i + 2] = colorPalette[i4 + 2]
                d[i + 3] = colorPalette[i4 + 3]
                d[i + 4] = 0xff
            end
        end
    elseif bits == 8
        for y in 0:(height - 1)
            padding = (off - 1 - startOffset) % 4
            if padding > 0
                off += 4 - padding
            end
            for x in 0:(width - 1)
                off > n && _bmpFail()
                index = Int(data[off])
                off += 1
                index >= colorPaletteSize && _bmpFail()
                i4 = 4 * index
                i = 4 * ((height - y - 1) * width + x)
                d[i + 1] = colorPalette[i4 + 1]
                d[i + 2] = colorPalette[i4 + 2]
                d[i + 3] = colorPalette[i4 + 3]
                d[i + 4] = 0xff
            end
        end
    elseif bits == 24
        for y in 0:(height - 1)
            padding = (off - 1 - startOffset) % 4
            if padding > 0
                off += 4 - padding
            end
            for x in 0:(width - 1)
                off - 1 + 2 >= n && _bmpFail()
                r = data[off + 2]
                g = data[off + 1]
                b = data[off]
                off += 3
                i = 4 * ((height - y - 1) * width + x)
                d[i + 1] = r
                d[i + 2] = g
                d[i + 3] = b
                d[i + 4] = 0xff
            end
        end
    else # bits == 32
        le32off(i::Int) = Int(data[i]) | (Int(data[i + 1]) << 8) |
            (Int(data[i + 2]) << 16) | (Int(data[i + 3]) << 24)
        for y in 0:(height - 1)
            for x in 0:(width - 1)
                off + 2 >= n && _bmpFail()
                color = le32off(off)
                if useAlpha
                    r = bmpMaskShift(UInt32(color), UInt32(redMask))
                    g = bmpMaskShift(UInt32(color), UInt32(greenMask))
                    b = bmpMaskShift(UInt32(color), UInt32(blueMask))
                    a = bmpMaskShift(UInt32(color), UInt32(alphaMask))
                    off += 4
                    i = 4 * ((height - y - 1) * width + x)
                    p = rgbx(rgba(r, g, b, a))
                    d[i + 1] = p.r
                    d[i + 2] = p.g
                    d[i + 3] = p.b
                    d[i + 4] = p.a
                else
                    r = bmpMaskShift(UInt32(color), UInt32(redMask))
                    g = bmpMaskShift(UInt32(color), UInt32(greenMask))
                    b = bmpMaskShift(UInt32(color), UInt32(blueMask))
                    off += 4
                    i = 4 * ((height - y - 1) * width + x)
                    p = rgbx(rgba(r, g, b, 0xff))
                    d[i + 1] = p.r
                    d[i + 2] = p.g
                    d[i + 3] = p.b
                    d[i + 4] = p.a
                end
            end
        end
    end

    if flipVert
        flipVertical(image)
    end

    return image
end

"""
    decodeDIB(::Vector{UInt8}; lpBitmapInfo=false)

Raise `ArgumentError` and direct callers to the complete-file BMP decoder.
"""
decodeDIB(::Vector{UInt8};lpBitmapInfo::Bool=false) =
    throw(ArgumentError("Raw DIB decoding is retired; use decodeBMP or ImageCodecs with a complete supported BMP file"))

"""
    decodeBMP(data::Vector{UInt8})

Check the bounded BMP header and decode a supported 24-bit or 32-bit
raster into owned premultiplied pixels in top-left row order.
"""
function decodeBMP(data::Vector{UInt8})
    ImageCodecs.inspect_image(data;format=:bmp)
    length(data) < 14 && _bmpFail()
    (data[1] != 0x42 || data[2] != 0x4d) && _bmpFail() # "BM"
    return _decodeDIB(data[15:end])
end

"""
    decodeBMPDimensions(data::Vector{UInt8})

Return the supported BMP file's positive width and height in pixels.
"""
function decodeBMPDimensions(data::Vector{UInt8})
    ImageCodecs.inspect_image(data;format=:bmp)
    length(data) < 26 && _bmpFail()
    (data[1] != 0x42 || data[2] != 0x4d) && _bmpFail()
    le32(i::Int) = Int(data[i]) | (Int(data[i + 1]) << 8) |
        (Int(data[i + 2]) << 16) | (Int(data[i + 3]) << 24)
    ile32(i::Int) = let v = le32(i)
        if v >= (1 << 31)
            v - (1 << 32)
        else
            v
        end
    end
    w = ile32(19)
    h = abs(ile32(23))
    return (w, h)
end

"""
    encodeDIB(image::Image)

Encode a 124-byte BITMAPV5 header and bottom-up straight RGBA pixels with
explicit channel masks. Return the DIB bytes that follow the file header.
"""
function encodeDIB(image::Image)
    out = Vector{UInt8}()
    addle32(v::Integer) = append!(out, [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
        UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)])
    addle16(v::Integer) = append!(out, [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)])

    addle32(124) # size of this header
    addle32(UInt32(image.width & 0xffffffff))
    addle32(UInt32(image.height & 0xffffffff))
    addle16(1) # planes
    addle16(32) # bits per pixel
    addle32(3) # BI_BITFIELDS
    addle32(32) # raw bitmap size
    addle32(2835) # print resolution x
    addle32(2835) # print resolution y
    addle32(0) # colors in palette
    addle32(0) # important colors
    addle32(0x000000ff) # red mask
    addle32(0x0000ff00) # green mask
    addle32(0x00ff0000) # blue mask
    addle32(0xff000000) # alpha mask
    addle32(0x73524742) # LCS_sRGB
    append!(out, zeros(UInt8, 64)) # V4/V5 fields (zero-filled) -> 124 total

    d = image.data
    for y in 0:(image.height - 1)
        for x in 0:(image.width - 1)
            i = 4 * ((image.height - 1 - y) * image.width + x)
            p = toStraightAlpha(ColorRGBX(d[i + 1], d[i + 2],
                d[i + 3], d[i + 4]))
            append!(out, [p.r, p.g, p.b, p.a])
        end
    end

    return String(out)
end

"""
    encodeBMP(image::Image)

Encode a complete BMP with a 14-byte file header and the masked V5 DIB.
"""
function encodeBMP(image::Image)
    out = Vector{UInt8}()
    append!(out, UInt8['B', 'M'])
    push!(out, 0, 0, 0, 0) # file size (patched below)
    push!(out, 0, 0, 0, 0) # reserved
    push!(out, 138, 0, 0, 0) # offset to pixel array (14 + 124-byte V5 header)
    dib = encodeDIB(image)
    append!(out, codeunits(dib))
    # Patch the file size at offset 2 (little-endian).
    v = UInt32(length(out))
    out[3] = UInt8(v & 0xff)
    out[4] = UInt8((v >> 8) & 0xff)
    out[5] = UInt8((v >> 16) & 0xff)
    out[6] = UInt8((v >> 24) & 0xff)
    return String(out)
end
