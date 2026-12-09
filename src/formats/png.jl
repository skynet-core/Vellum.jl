# ---------- PNG ----------
# PNGFiles handles the codec. Decoding premultiplies straight-alpha pixels,
# and encoding converts them back to straight RGBA. Sixteen-bit samples are
# quantized by (v*255+32767) div 65535. Dimension reads stop at IHDR.

const _PNGFILES_PKGID = Base.PkgId(
    Base.UUID("f57f5aa1-a3ce-4bc8-8ab9-96f992907883"), "PNGFiles")

"""Load the packaged PNGFiles dependency on first use."""
_requirePngFiles() = Base.require(_PNGFILES_PKGID)

"""Resolve and invoke the lazy codec reader in the latest Julia world."""
function _pngLoad(data::Vector{UInt8})
    m = _requirePngFiles()
    return Base.invokelatest(() -> m.load(IOBuffer(data); expand_paletted = true))
end

"""
Decode PNG bytes into an `Image`:
straight RGBA in, premultiplied stored pixels out.
"""
function decodePNG(data::Vector{UInt8})
    _requirePngFiles()
    # Keep the decoded matrix in scope after the try block.
    pixels = nothing
    try
        pixels = _pngLoad(data)
    catch
        throw(ArgumentError("Invalid PNG buffer, unable to load"))
    end
    h = size(pixels, 1)
    w = size(pixels, 2)
    image = newImage(w, h)
    # `_pngLoad` dispatches through `invokelatest`, so `pixels` reaches here
    # as `Any`; the kernel function is specialized on the concrete element
    # type (function-barrier pattern, per the performance manual), keeping
    # the per-pixel loop hot instead of a generic getindex per pixel.
    _decodePngPixels!(pixels, image.data, w, h)
    return image
end

"""
Kernel for `decodePNG`: straight Gray/GrayA/RGB/RGBA ColorTypes pixels.
Gray uses `val`, not `value`; N0f8/N0f16 channels retain raw `.i` samples.
The conversion explicitly quantizes 16-bit samples before premultiplication.
Channel fields are tested once on concrete `C`, never per pixel; no hidden
color-profile interpretation is promised by this legacy conversion helper.
"""
function _decodePngPixels!(pixels::AbstractMatrix{C}, d::Vector{UInt8}, w::Int, h::Int) where {C}
    fn = fieldnames(C)
    hasG = :g in fn
    hasB = :b in fn
    hasA = :alpha in fn
    # (y, x) ranges over the matrix; every d[..] access stays in range.
    @inbounds for y in 1:h
        row = 4 * (y - 1) * w
        for x in 1:w
            c = pixels[y, x]
            r = _pngByte(hasG ? c.r.i : c.val.i)
            g = hasG ? _pngByte(c.g.i) : r
            b = hasB ? _pngByte(c.b.i) : g
            a = hasA ? _pngByte(c.alpha.i) : UInt8(0xff)
            # chroma `rgbx(ColorRGBA)`: straight -> premultiplied,
            # `(v * a + 127) div 255`.
            ai = Int(a)
            o = row + 4 * (x - 1)
            d[o + 1] = UInt8((Int(r) * ai + 127) ÷ 255)
            d[o + 2] = UInt8((Int(g) * ai + 127) ÷ 255)
            d[o + 3] = UInt8((Int(b) * ai + 127) ÷ 255)
            d[o + 4] = a
        end
    end
    return nothing
end

_pngByte(value::UInt8) = value
_pngByte(value::UInt16) = UInt8((UInt32(value) * 255 + 32767) ÷ 65535)

"""Encode an image to PNG after converting stored pixels to straight RGBA."""
function encodePNG(image::Image)
    png = _requirePngFiles()
    d = image.data
    w = image.width
    h = image.height
    # PNGFiles.save expects a column-major (height, width, 4) RGBA array.
    # Fill its linear layout ((c-1)*w*h + x*h + y), then reshape without copying.
    out = Vector{UInt8}(undef, h * w * 4)
    plane = w * h
    @inbounds for y in 0:(h - 1)
        srow = 4 * y * w
        for x in 0:(w - 1)
            i = srow + 4 * x
            a = d[i + 4]
            k = x * h + y
            c = a == 0xff ? ColorRGBA(d[i + 1], d[i + 2], d[i + 3], a) :
                toStraightAlpha(ColorRGBX(d[i + 1], d[i + 2], d[i + 3], a))
            out[k + 1] = c.r
            out[k + plane + 1] = c.g
            out[k + 2 * plane + 1] = c.b
            out[k + 3 * plane + 1] = c.a
        end
    end
    try
        buf = IOBuffer()
        # invokelatest: PNGFiles may be required (lazy discovery, D028) by
        # this very call, so `save` can be newer than this method instance.
        Base.invokelatest(() -> png.save(buf, reshape(out, h, w, 4)))
        seekstart(buf)
        return read(buf)
    catch
        throw(ArgumentError("Unexpected error compressing PNG image data"))
    end
end

"""Read the PNG width and height from the IHDR header."""
function decodePNGDimensions(data::Vector{UInt8})
    # 8 signature + (4 len + 4 type + 13 IHDR data + 4 CRC) + trailing room.
    length(data) < 8 + (8 + 13 + 4) + 4 &&
        throw(ArgumentError("Invalid PNG buffer, unable to load"))
    signature = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
    if data[1:8] != signature
        throw(ArgumentError("Invalid PNG buffer, unable to load"))
    end
    # First chunk must be IHDR (length 13). Convert to Int before shifting:
    # this build's `UInt8 << n` wraps to UInt8, losing high bytes for
    # dimensions over 255.
    be32(q::Int) = (Int(data[q]) << 24) | (Int(data[q + 1]) << 16) |
        (Int(data[q + 2]) << 8) | Int(data[q + 3])
    len = be32(9)
    if len != 13 || data[13:16] != UInt8[0x49, 0x48, 0x44, 0x52]
        throw(ArgumentError("Invalid PNG buffer, unable to load"))
    end
    w = be32(17)
    h = be32(21)
    return (w, h)
end

"""
Concise REPL/notebook text display for `Image` (the default struct display
would dump the whole pixel buffer).
"""
function Base.show(io::IO, ::MIME"text/plain", image::Image)
    println(io, "Vellum image: ", image.width, "x", image.height,
        " premultiplied RGBA")
    return nothing
end

Base.showable(::MIME"text/plain", ::Image) = true

"""
PNG display (IJulia/Pluto rich output): encodes through `encodePNG`
(PNGFiles). `showable` reports availability so frontends
fall back to the text display in core-only environments instead of
showing an error.
"""
function Base.show(io::IO, ::MIME"image/png", image::Image)
    write(io, encodePNG(image))
    return nothing
end

function Base.showable(::MIME"image/png", ::Image)
    # Availability check only — never load the codec (lazy discovery, D028).
    return Base.locate_package(_PNGFILES_PKGID) !== nothing
end
