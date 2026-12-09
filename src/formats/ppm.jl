# ---------- PPM output ----------

"""
    encodePPM(image::Image) -> String

Encode `image` as binary P6 using
`"P6\\n{w} {h}\\n255\\n"` plus the stored r, g, b of every pixel in row-major
order (alpha dropped).
"""
function encodePPM(image::Image)
    d = image.data
    n = length(d)
    rgb = Vector{UInt8}(undef, n - n ÷ 4)
    j = 1
    for i in 1:4:n
        rgb[j] = d[i]
        rgb[j + 1] = d[i + 1]
        rgb[j + 2] = d[i + 2]
        j += 3
    end
    return "P6\n$(image.width) $(image.height)\n255\n" * String(rgb)
end

"""
    writePPM(path::String, image::Image)

Write `image` to `path` as binary PPM (P6).
"""
function writePPM(path::String, image::Image)
    write(path, encodePPM(image))
    return nothing
end

"""
    PPM_SIGNATURES

Magic values used to recognize binary and retired plain PPM input.
"""
const PPM_SIGNATURES = ("P3", "P6")

"""
    PPM_WS

ASCII whitespace bytes allowed between the fields of a PPM header.
"""
const PPM_WS = (0x20,0x09,0x0d,0x0a,0x0b,0x0c)

"""
    decodePPM(data::Vector{UInt8}) -> Image

Decode one binary P6 image with max sample 255 into owned, opaque RGBA8.
The header budget and raster extent are checked before allocating pixels.
Throw `ArgumentError` when the raster length differs from the declared size.
"""
function decodePPM(data::Vector{UInt8})
    return ImageCodecs.ppm_pixels(data,ImageCodecs.CodecLimits(),Returns(false))
end

"""
    decodePPMDimensions(data::Vector{UInt8}) -> Tuple{Int,Int}

Return the validated binary P6 width and height in pixels from the header.
"""
function decodePPMDimensions(data::Vector{UInt8})
    header = ImageCodecs.inspect_image(data;format=:ppm)
    return header.width,header.height
end
