# ---------- GIF ----------
# Each frame is presented before disposal. Disposal 2 clears to the
# background color (transparent without a global color table), and
# disposal 3 restores the previous canvas.

"""
    GIF_SIGNATURES

Magic strings admitted by the GIF87a and GIF89a decoder.
"""
const GIF_SIGNATURES = ("GIF87a", "GIF89a")

"""
    Gif

Owned composited frames, per-frame delays and total duration in seconds,
disposal operations, and the optional encoded loop count.
"""
struct Gif
    frames::Vector{Image}
    intervals::Vector{Float32}
    duration::Float32
    disposals::Vector{Symbol}
    loop_count::Union{Nothing,Int}
end

"""
    Gif(frames, intervals, duration)

Wrap precomposited frames and timing in seconds. The frame vector, images
and intervals are retained. Disposal and looping metadata default to unspecified.
"""
Gif(frames, intervals, duration) = Gif(frames, intervals, duration, fill(:unspecified,length(frames)), nothing)

"""
    _gifFail(reason::String="unable to load")

Reject an invalid GIF stream with its decoding context.
"""
function _gifFail(reason::String = "unable to load")
    throw(ArgumentError("Invalid GIF buffer, $(reason)"))
end
"""
    _gifLimit(reason)

Report a GIF budget failure through the image-codec API.
"""
_gifLimit(reason) = ImageCodecs.fail(:resource_limit,"GIF $reason")

"""
    gifRead16(data::Vector{UInt8}, i::Int) -> Int

Read one unsigned little-endian GIF field at the one-based byte index `i`.
"""
function gifRead16(data::Vector{UInt8}, i::Int)
    return Int(data[i]) | (Int(data[i + 1]) << 8)
end

"""
    gif_composite_indices!(canvas::Image, indices::Vector{UInt8}, palette::Vector{UInt8},
                           left, top, width, height, interlaced, transparent, cancelled)

Draw one admitted rectangle into the logical screen. Palette entries are
opaque RGBA bytes and `transparent` is a palette index, or `-1`. Interlaced
rows arrive in pass order. The indices list contains exactly `width * height`
entries and the rectangle lies entirely within the canvas.
"""
function gif_composite_indices!(canvas::Image,indices::Vector{UInt8},palette::Vector{UInt8},
                                left,top,width,height,interlaced,transparent,cancelled)
    passes = interlaced ? (0:8:height-1,4:8:height-1,2:4:height-1,1:2:height-1) : (0:height-1,)
    palette_size = length(palette) ÷ 4
    src = 1
    pixels = canvas.data
    for pass in passes, row in pass
        ImageCodecs.check_cancel(cancelled)
        dst = 4*((top+row)*canvas.width+left)+1
        @inbounds for _ in 1:width
            color = Int(indices[src])
            color < palette_size || _gifFail("palette index outside table")
            if color != transparent
                offset = 4color+1
                pixels[dst] = palette[offset]
                pixels[dst+1] = palette[offset+1]
                pixels[dst+2] = palette[offset+2]
                pixels[dst+3] = 0xff
            end
            src += 1
            dst += 4
        end
    end
    return canvas
end

"""
    decodeGIF(data::Vector{UInt8}; max_pixels, max_frames, max_decoded_bytes,
              max_encoded_bytes, cancelled) -> Gif

Decode GIF87a or GIF89a into owned logical-screen frames. Decode LZW,
interlacing, local palettes, transparency, disposal and frame delays. The
limits bound pixel count, retained frame count, decoded and encoded bytes.
"""
function decodeGIF(data::Vector{UInt8}; max_pixels::Int=64*1024*1024,
                   max_frames::Int=256, max_decoded_bytes::Int=512*1024*1024,
                   max_encoded_bytes::Int=128*1024*1024,
                   cancelled::Function=()->false)
    max_pixels > 0 && max_frames > 0 && max_decoded_bytes > 0 && max_encoded_bytes > 0 ||
        throw(ArgumentError("GIF limits must be positive"))
    length(data) <= max_encoded_bytes || _gifLimit("encoded byte limit")
    ImageCodecs.check_cancel(cancelled)
    length(data) < 13 && _gifFail()
    sig = String(data[1:6])
    sig in GIF_SIGNATURES || throw(ArgumentError("Invalid GIF file signature"))

    screenWidth = gifRead16(data, 7)
    screenHeight = gifRead16(data, 9)
    screenWidth > 0 && screenHeight > 0 || _gifFail("empty screen")
    screenWidth <= max_pixels ÷ screenHeight || _gifLimit("pixel limit")
    screenBytes = Base.checked_mul(Base.checked_mul(screenWidth,screenHeight),4)
    screenBytes <= max_decoded_bytes || _gifLimit("decoded byte limit")
    globalFlags = Int(data[11])
    hasGlobalColorTable = (globalFlags & 0x80) != 0
    globalColorTableSize = 1 << ((globalFlags & 0x07) + 1)
    bgColorIndex = Int(data[12])

    if hasGlobalColorTable && bgColorIndex >= globalColorTableSize
        _gifFail()
    end

    pos = 14 # 1-based
    n = length(data)

    globalColorTable = Vector{UInt8}()
    bgColor = (UInt8(0), UInt8(0), UInt8(0), UInt8(0))
    if hasGlobalColorTable
        pos + globalColorTableSize * 3 - 1 > n && _gifFail()
        globalColorTable = Vector{UInt8}(undef, 4 * globalColorTableSize)
        for i in 0:(globalColorTableSize - 1)
            o = pos + 3 * i
            globalColorTable[4 * i + 1] = data[o]
            globalColorTable[4 * i + 2] = data[o + 1]
            globalColorTable[4 * i + 3] = data[o + 2]
            globalColorTable[4 * i + 4] = 0xff
        end
        pos += globalColorTableSize * 3
        bgColor = (globalColorTable[4 * bgColorIndex + 1],
            globalColorTable[4 * bgColorIndex + 2],
            globalColorTable[4 * bgColorIndex + 3],
            globalColorTable[4 * bgColorIndex + 4])
    end

    function skipSubBlocks()
        while true
            pos > n && _gifFail()
            subBlockSize = Int(data[pos])
            pos += 1
            subBlockSize == 0 && break
            pos += subBlockSize
            pos > n && _gifFail()
        end
        return nothing
    end

    # Control extension state (applies to the next image only).
    ceFields = UInt8(0)
    ceDelayTime = 0
    ceTransparentColorIndex = UInt8(0)

    frames = Vector{Image}()
    intervals = Vector{Float32}()
    disposals = Symbol[]
    loop_count = nothing
    canvas = newImage(screenWidth,screenHeight)
    for i in 1:4:length(canvas.data), channel in 1:4
        canvas.data[i+channel-1] = bgColor[channel]
    end

    while true
        ImageCodecs.check_cancel(cancelled)
        pos > n && _gifFail()
        blockType = Int(data[pos])
        pos += 1

        if blockType == 0x2c
            length(frames) < max_frames || _gifLimit("frame limit")
            length(frames) < max_decoded_bytes ÷ screenBytes || _gifLimit("decoded byte limit")
            # Image descriptor
            pos + 9 > n && _gifFail()
            imageLeftPos = gifRead16(data, pos)
            imageTopPos = gifRead16(data, pos + 2)
            imageWidth = gifRead16(data, pos + 4)
            imageHeight = gifRead16(data, pos + 6)
            imageFlags = Int(data[pos + 8])
            hasLocalColorTable = (imageFlags & 0x80) != 0
            interlaced = (imageFlags & 0x40) != 0
            localColorTableSize = 1 << ((imageFlags & 0x07) + 1)
            pos += 9

            (imageWidth <= 0 || imageHeight <= 0 || imageWidth > screenWidth ||
                imageHeight > screenHeight || imageLeftPos > screenWidth-imageWidth ||
                imageTopPos > screenHeight-imageHeight) &&
                throw(ArgumentError("Invalid GIF frame dimensions"))

            localColorTable = Vector{UInt8}()
            if hasLocalColorTable
                pos + localColorTableSize * 3 - 1 > n && _gifFail()
                localColorTable = Vector{UInt8}(undef, 4 * localColorTableSize)
                for i in 0:(localColorTableSize - 1)
                    o = pos + 3 * i
                    localColorTable[4 * i + 1] = data[o]
                    localColorTable[4 * i + 2] = data[o + 1]
                    localColorTable[4 * i + 3] = data[o + 2]
                    localColorTable[4 * i + 4] = 0xff
                end
                pos += localColorTableSize * 3
            end

            pos > n && _gifFail()
            minCodeSize = Int(data[pos])
            pos += 1
            (minCodeSize < 2 || minCodeSize > 8) && _gifFail()

            # Collect the LZW data sub-blocks.
            lzwData = Vector{UInt8}()
            while true
                pos > n && _gifFail()
                subBlockSize = Int(data[pos])
                pos += 1
                subBlockSize == 0 && break
                pos + subBlockSize - 1 > n && _gifFail()
                append!(lzwData, data[pos:(pos + subBlockSize - 1)])
                pos += subBlockSize
            end

            clearCode = 1 << minCodeSize
            endCode = clearCode + 1

            # GIF LZW packs variable-width codes least significant bit first.
            byteIdx = 0
            bitPos = 0
            function readBits(count::Int)
                value = 0
                for i in 0:(count - 1)
                    if bitPos == 8
                        bitPos = 0
                        byteIdx += 1
                    end
                    byteIdx >= length(lzwData) && _gifFail()
                    value |= ((Int(lzwData[byteIdx + 1]) >> bitPos) & 1) << i
                    bitPos += 1
                end
                return value
            end

            colorIndexes = UInt8[]
            codeSize = minCodeSize + 1
            # table: (offset, len) sequences; entries 0..endCode unused at first.
            table = Vector{Tuple{Int,Int}}(undef, endCode + 1)
            prev = (0, 0)
            pixelCount = imageWidth * imageHeight

            while true
                ImageCodecs.check_cancel(cancelled)
                code = readBits(codeSize)
                if code == endCode
                    break
                end
                if code == clearCode
                    codeSize = minCodeSize + 1
                    resize!(table, endCode + 1)
                    prev = (0, 0)
                    continue
                end
                if length(table) == (1 << codeSize) - 1 && codeSize < 12
                    codeSize += 1
                end
                start = length(colorIndexes)
                if code < length(table)
                    if code < clearCode
                        length(colorIndexes) < pixelCount || _gifFail("too many pixels")
                        push!(colorIndexes, code)
                        if prev[2] > 0
                            length(table) < 4096 && push!(table, (prev[1], prev[2] + 1))
                        end
                        prev = (start, 1)
                    else
                        (offset, len) = table[code + 1]
                        length(colorIndexes) <= pixelCount-len || _gifFail("too many pixels")
                        for i in 0:(len - 1)
                            push!(colorIndexes, colorIndexes[offset + i + 1])
                        end
                        length(table) < 4096 && push!(table, (prev[1], prev[2] + 1))
                        prev = (start, len)
                    end
                else
                    code == length(table) || _gifFail("invalid LZW code")
                    prev[2] == 0 && _gifFail()
                    length(colorIndexes) <= pixelCount-prev[2]-1 || _gifFail("too many pixels")
                    for i in 0:(prev[2] - 1)
                        push!(colorIndexes, colorIndexes[prev[1] + i + 1])
                    end
                    push!(colorIndexes, colorIndexes[prev[1] + 1])
                    length(table) < 4096 && push!(table, (start, prev[2] + 1))
                    prev = (start, prev[2] + 1)
                end
            end

            length(colorIndexes) != imageWidth * imageHeight && _gifFail()

            transparentColorIndex = -1
            if (Int(ceFields) & 1) != 0
                transparentColorIndex = Int(ceTransparentColorIndex)
            end

            colorTable = hasLocalColorTable ? localColorTable : globalColorTable
            disposalMethod = (Int(ceFields) & 0x1c) >> 2
            disposalMethod <= 3 || _gifFail("unsupported disposal method")
            isempty(frames) && transparentColorIndex >= 0 && fill!(canvas.data,0)
            restore = disposalMethod == 3
            target = restore ? copy(canvas) : canvas
            gif_composite_indices!(target,colorIndexes,colorTable,imageLeftPos,imageTopPos,
                                   imageWidth,imageHeight,interlaced,transparentColorIndex,cancelled)
            push!(frames,restore ? target : copy(canvas))
            push!(disposals,(:unspecified,:keep,:background,:previous)[disposalMethod+1])
            # Disposal affects the next frame, and only this image's rectangle.
            if disposalMethod == 2
                for y in 0:imageHeight-1, x in 0:imageWidth-1, channel in 1:4
                    dst = 4*((y+imageTopPos)*screenWidth+x+imageLeftPos)
                    canvas.data[dst+channel] = transparentColorIndex == bgColorIndex ? UInt8(0) : bgColor[channel]
                end
            end

            push!(intervals, Float32(ceDelayTime) / Float32(100))

            # The control extension applies to one image only.
            ceFields = UInt8(0)
            ceDelayTime = 0
            ceTransparentColorIndex = UInt8(0)

        elseif blockType == 0x21
            # Extension
            pos > n && _gifFail()
            extensionType = Int(data[pos])
            pos += 1

            if extensionType == 0xf9
                # Graphic Control Extension
                pos > n && _gifFail()
                blockSize = Int(data[pos])
                pos += 1
                blockSize != 4 && _gifFail()
                pos + blockSize - 1 > n && _gifFail()
                ceFields = data[pos]
                ceDelayTime = gifRead16(data, pos + 1)
                ceTransparentColorIndex = data[pos + 3]
                pos += blockSize
                pos <= n && data[pos] == 0 || _gifFail("missing control terminator")
                pos += 1
            elseif extensionType == 0xfe
                # Comment
                skipSubBlocks()
            elseif extensionType == 0xff
                # Application specific
                pos > n && _gifFail()
                blockSize = Int(data[pos])
                pos += 1
                blockSize != 11 && _gifFail()
                pos + blockSize - 1 > n && _gifFail()
                application = String(data[pos:pos+blockSize-1])
                pos += blockSize
                if application in ("NETSCAPE2.0","ANIMEXTS1.0") &&
                   pos + 3 <= n && data[pos] == 3 && data[pos+1] == 1
                    loop_count = gifRead16(data,pos+2)
                end
                skipSubBlocks()
            else
                throw(ArgumentError(
                    "Unexpected GIF extension type $(
                        _upperHex4(extensionType))"))
            end

        elseif blockType == 0x3b
            # Trailer
            break
        else
            throw(ArgumentError(
                "Unexpected GIF block type $(
                    _upperHex4(blockType))"))
        end
    end

    duration = Float32(0)
    for interval in intervals
        duration += interval
    end

    isempty(frames) && _gifFail("no image frames")
    return Gif(frames, intervals, duration, disposals, loop_count)
end

"""
    decodeGIFDimensions(data::Vector{UInt8}) -> Tuple{Int,Int}

Read the logical screen width and height in pixels from the first ten GIF
bytes. Throw `ArgumentError` if the prefix is too short or its magic is invalid.
"""
function decodeGIFDimensions(data::Vector{UInt8})
    length(data) < 10 && _gifFail()
    String(data[1:6]) in GIF_SIGNATURES ||
        throw(ArgumentError("Invalid GIF file signature"))
    return (gifRead16(data, 7), gifRead16(data, 9))
end

"""
    newImage(gif::Gif) -> Image

Return an independent copy of the first composited frame. Throw
`ArgumentError` for a sequence with no frames.
"""
function newImage(gif::Gif)
    length(gif.frames) == 0 && _gifFail()
    return copy(gif.frames[1])
end
