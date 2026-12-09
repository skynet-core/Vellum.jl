"""
    qualification_dib(width, height, bits, rows; palette=UInt8[], used=0)

Write a BITMAPINFOHEADER, color table and already padded scanlines in file order.
"""
function qualification_dib(width,height,bits,rows;palette=UInt8[],used=0)
    out = IOBuffer()
    for field in (40,width,height)
        write(out,htol(Int32(field)))
    end
    write(out,htol(UInt16(1)),htol(UInt16(bits)))
    for field in (0,length(rows),0,0,used,0)
        write(out,htol(UInt32(field)))
    end
    write(out,palette,rows)
    return take!(out)
end

"""
    qualification_bmp(dib, pixel_offset)

Add the file header to a DIB. `pixel_offset` counts bytes from file start.
"""
function qualification_bmp(dib,pixel_offset)
    out = IOBuffer()
    write(out,"BM",htol(UInt32(14+length(dib))),UInt32(0),htol(UInt32(pixel_offset)),dib)
    return take!(out)
end

"""
    test_bmp_scanlines()

Check top-down true color and the maintained private indexed decoder across
partial bytes, palette entries and DWORD-padded row boundaries.
"""
function test_bmp_scanlines()
    C = ImageCodecs
    top_down = qualification_dib(2,-2,32,UInt8[0,0,255,30, 0,255,0,0, 255,0,0,255, 192,128,64,4])
    bmp = qualification_bmp(top_down,54)
    rgba = UInt8[255,0,0,255, 0,255,0,255, 0,0,255,255, 64,128,192,255]
    @test decodeBMPDimensions(bmp) == (2,2)
    @test decodeBMP(bmp).data == rgba
    decoded = C.decode_image(bmp)
    try
        @test decoded.source.alpha === :none && decoded.buffer.owner.bytes == rgba
    finally
        close(decoded)
    end
    @test_throws ArgumentError decodeDIB(top_down)
    rgb = qualification_dib(1,1,32,UInt8[51,102,153,169])
    masks = UInt8[255,0,0,0, 0,255,0,0, 0,0,255,0]
    masked = vcat(rgb[1:16],UInt8[3,0,0,0],rgb[21:40],masks,rgb[41:end])
    @test Vellum._decodeDIB(masked;lpBitmapInfo=true).data == UInt8[51,102,153,255]

    palette = UInt8[0,0,255,0, 0,255,0,0, 255,0,0,0]
    red,green,blue = rgbx(255,0,0,255),rgbx(0,255,0,255),rgbx(0,0,255,255)
    mono = qualification_dib(9,2,1,UInt8[0x55,0,0,0, 0xaa,0x80,0,0];palette=palette[1:8])
    pixels = Vellum._decodeDIB(mono)
    @test [pixels[1,x] for x in 1:9] == repeat([green,red],5)[1:9]
    @test [pixels[2,x] for x in 1:9] == repeat([red,green],5)[1:9]
    for (bits,rows) in ((4,UInt8[0x10,0x20,0,0, 0x02,0x10,0,0]),
                       (8,UInt8[1,0,2,0, 0,2,1,0]))
        dib = qualification_dib(3,2,bits,rows;palette,used=3)
        indexed = Vellum._decodeDIB(dib)
        @test [indexed[1,x] for x in 1:3] == [red,blue,green]
        @test [indexed[2,x] for x in 1:3] == [green,red,blue]
        @test_throws "indexed/compressed BMP compatibility support is retired" C.inspect_image(qualification_bmp(dib,66))
    end
end

"""
    test_jpeg_display_dimensions(big_endian)

Check the dimensions API with both Exif byte orders, an additional APP1
record and a Huffman table declared before the frame header.
"""
function test_jpeg_display_dimensions(big_endian)
    @test decodeJPEGDimensions(big_endian) == (8,16)
    @test big_endian[3:4] == UInt8[0xff,0xe1]
    suffix = 5+((Int(big_endian[5])<<8)|Int(big_endian[6]))
    little = UInt8[0xff,0xe1,0,34, 0x45,0x78,0x69,0x66,0,0,
        0x49,0x49,42,0,8,0,0,0, 1,0, 0x12,1,3,0,1,0,0,0,6,0,0,0, 0,0,0,0]
    xmp = UInt8[0xff,0xe1,0,9,0x58,0x4d,0x50,0,0,0,0]
    tagged = vcat(big_endian[1:2],little,xmp,big_endian[suffix:end])
    @test ImageCodecs.inspect_image(tagged).orientation == 6
    @test decodeJPEGDimensions(tagged) == (8,16)
    @test decodeImageDimensions(tagged) == (8,16)
    image = ImageCodecs.decode_image(tagged)
    try
        metadata = Vellum.ImageStorage.image_metadata(image.buffer)
        @test (metadata.width,metadata.height) == (8,16)
        @test image.report.orientation_copy_bytes == 8*16*4
    finally
        close(image)
    end

    table = findfirst(i -> tagged[i] == 0xff && tagged[i+1] == 0xc4,1:length(tagged)-1)
    @test table !== nothing
    stop = table+1+((Int(tagged[table+2])<<8)|Int(tagged[table+3]))
    before_frame = vcat(tagged[1:2],UInt8[0xff],tagged[table:stop],tagged[3:table-1],tagged[stop+1:end])
    @test decodeJPEGDimensions(before_frame) == (8,16)
    @test ImageCodecs.inspect_image(before_frame).orientation == 6
end

"""
    test_qoi_chunks()

Check exact straight and premultiplied colors, maximum runs, dimensions-only
input and malformed payload rejection against the QOI wire format.
"""
function test_qoi_chunks()
    header = UInt8[0x71,0x6f,0x69,0x66, 0,0,0,67, 0,0,0,1, 4,0]
    marker = UInt8[0,0,0,0,0,0,0,1]
    body = UInt8[0x55, 0xa5,0x67, 0xfe,100,110,120, 0xff,64,128,192,128, 0x0f, 0xfd]
    bytes = vcat(header,body,marker)
    expected = UInt8[255,255,255,255, 2,4,3,255, 100,110,120,255, 64,128,192,128]
    append!(expected,repeat(UInt8[100,110,120,255],63))
    @test decode_qoi(bytes).data == expected
    @test decode_qoi_dimensions(bytes[1:12]) == (67,1)
    @test decodeImageDimensions(bytes[1:12]) == (67,1)
    @test_throws ArgumentError decode_qoi_dimensions(bytes[1:11])
    @test_throws ArgumentError decode_qoi_dimensions(vcat(header[1:4],zeros(UInt8,8)))
    @test decode_qoi(collect(codeunits(encode_qoi(decode_qoi(bytes))))).data == expected
    @test decode_qoi(vcat(header[1:7],0x3e,header[9:end],0xfd,marker)).data ==
        repeat(UInt8[0,0,0,255],62)

    linear_header = UInt8[header[1:7]...,1,header[9:13]...,1]
    linear = vcat(linear_header,UInt8[0xff,64,128,255,128],marker)
    @test decode_qoi(linear).colorspace === Vellum.Linear
    @test decodeImage(linear).data == UInt8[69,94,128,128]
    bounded = ImageCodecs.decode_image(linear)
    try
        @test bounded.buffer.owner.bytes == UInt8[69,94,128,128]
    finally
        close(bounded)
    end
    @test decode_qoi(vcat(linear_header,0xc0,marker)).data == UInt8[0,0,0,255]
    @test decode_qoi(vcat(linear_header,0x00,marker)).data == zeros(UInt8,4)
    for chunks in (UInt8[],UInt8[0xfe,1,2],UInt8[0xff,1,2,3],UInt8[0xa0],UInt8[0xc1],UInt8[0x00,0x01])
        malformed = vcat(linear_header,chunks,marker)
        @test_throws ArgumentError decode_qoi(malformed)
        @test_throws ImageCodecs.CodecError ImageCodecs.decode_image(malformed)
    end
    for (offset,value) in ((1,0),(8,0),(13,2),(14,2),(length(linear),0),(length(linear)-5,1))
        malformed = copy(linear)
        malformed[offset] = value
        @test_throws ArgumentError decode_qoi(malformed)
    end
    # One chunk can produce at most 62 pixels. Reject impossible dimensions before allocating them.
    oversized = copy(linear_header)
    oversized[5:8] .= UInt8[0,1,0,0]
    impossible = vcat(oversized,0xfd,marker)
    @test_throws ArgumentError decode_qoi(impossible)
    error_bytes = @allocated try
        decode_qoi(impossible)
    catch err
        err isa ArgumentError || rethrow()
    end
    @test error_bytes < 32_000
    @test_throws ArgumentError encode_qoi(Qoi(1,1,2,Vellum.sRBG,zeros(UInt8,4)))
    @test_throws ArgumentError encode_qoi(Qoi(1,1,4,Vellum.sRBG,zeros(UInt8,3)))
    @test_throws ArgumentError encode_qoi(Qoi(1,1,4,Vellum.sRBG,zeros(UInt8,5)))
    @test_throws ArgumentError encode_qoi(Qoi(0,1,4,Vellum.sRBG,UInt8[]))
end

"""
    test_ppm_boundaries()

Exercise the binary raster boundary, shared header budgets, cancellation and
rejection of the retired PPM profiles through both public APIs.
"""
function test_ppm_boundaries()
    C = ImageCodecs
    rgb = UInt8[0x23,0x0a,0xff,0x20,0x0d,0x00]
    expected = UInt8[0x23,0x0a,0xff,0xff,0x20,0x0d,0x00,0xff]
    for prefix in ("P6\n# sizes\n2 1\n255\n", "P6\r\n2\t1\r\n255\r\n", "P6# magic\r2# width\r1\v255 ")
        bytes = vcat(collect(codeunits(prefix)),rgb)
        @test decodePPMDimensions(bytes) == (2,1)
        @test decodePPM(bytes).data == expected
        decoded = C.decode_image(IOBuffer(bytes);limits=C.CodecLimits(header_bytes=ncodeunits(prefix)))
        try
            @test decoded.buffer.owner.bytes == expected
            @test decoded.report.encoded_buffer_bytes == length(bytes)
        finally
            close(decoded)
        end
    end
    header = collect(codeunits("P6\n1 1\n255\r"))
    for raw in (UInt8[0x0a,0x23,0x20],UInt8[0x0d,0x0a,0x00])
        bytes = vcat(header,raw)
        @test decodePPM(bytes).data == vcat(raw,0xff)
        io = IOBuffer(bytes)
        @test C.inspect_image(io;format=:ppm).width == 1
        @test position(io) == length(header) && read(io) == raw
    end
    stream = Base.BufferStream()
    write(stream,vcat(header,UInt8[1,2,3]))
    closewrite(stream)
    try
        @test C.inspect_image(stream;format=:ppm).height == 1
        @test read(stream) == UInt8[1,2,3]
    finally
        close(stream)
    end
    for prefix in ("P3\n1 1\n255\n", "P6\n1 1\n15\n", "P6\n1 1\n65535\n")
        bytes = collect(codeunits(prefix))
        @test_throws "compatibility support is retired" decodePPM(bytes)
        @test_throws "compatibility support is retired" C.inspect_image(bytes)
    end
    for prefix in ("P6\nab 1\n255\n", "P6\n1 0\n255\n", "P6\n1 1\n255", "P6\n# unfinished")
        @test_throws C.CodecError decodePPMDimensions(collect(codeunits(prefix)))
    end
    data = vcat(header,UInt8[1,2,3])
    @test_throws "header byte limit exceeded" C.decode_image(data;limits=C.CodecLimits(header_bytes=length(header)-1))
    @test_throws "encoded byte limit exceeded" C.decode_image(data;limits=C.CodecLimits(encoded_bytes=length(data)-1))
    @test_throws "decoded byte limit exceeded" C.decode_image(data;limits=C.CodecLimits(decoded_bytes=3))
    @test_throws "PPM raster length" decodePPM(data[1:end-1])
    @test_throws "PPM raster length" C.decode_image(vcat(data,0x00))
    checks = Ref(0)
    @test_throws "codec operation cancelled" C.ppm_pixels(data,C.CodecLimits(),()->(checks[]+=1)>length(header))
    extra = vcat(header,zeros(UInt8,3*256*1024))
    @test_throws ArgumentError decodePPM(extra)
    allocated = @allocated try
        decodePPM(extra)
    catch error
        error isa ArgumentError || rethrow()
    end
    @test allocated < 128*1024
    mktempdir() do dir
        path = joinpath(dir,"pixel.ppm")
        image = decodePPM(data)
        @test isnothing(writePPM(path,image))
        @test decodePPM(read(path)).data == image.data
    end
end

"""
    qualification_gif_rectangle(indices, width, height; left, top, flags, palette)

Construct a small independent GIF rectangle using a three-bit clear and one
literal code per pixel. `indices` are supplied in the encoded row order.
"""
function qualification_gif_rectangle(indices,width,height;left=0,top=0,flags=0,palette=UInt8[])
    bits = UInt8[]
    position = 0
    for code in Iterators.flatten((Iterators.flatten((4,index) for index in indices),(5,))), bit in 0:2
        iszero(position & 7) && push!(bits,0)
        bits[end] |= UInt8(((code >> bit) & 1) << (position & 7))
        position += 1
    end
    out = UInt8[0x2c,left,0,top,0,width,0,height,0,flags,palette...,2]
    for start in 1:255:length(bits)
        block = @view bits[start:min(start+254,end)]
        push!(out,UInt8(length(block)))
        append!(out,block)
    end
    push!(out,0)
    return out
end

"""
    test_gif_palette_passes()

Check all four interlace passes, transparency, local palette lifetime,
restore-to-previous disposal and both LZW dictionary cases.
"""
function test_gif_palette_passes()
    C = ImageCodecs
    header = UInt8[codeunits("GIF89a")...,3,0,10,0,0x80,0,0,0,0,0,255,0,0]
    local_colors = UInt8[0,0,255,0,255,0]
    rows = ((1,0),(0,1),(1,1),(0,0),(1,0),(0,1),(0,0),(1,1),(0,1),(1,0))
    indices = Iterators.flatten(rows[row] for row in (1,9,5,3,7,2,4,6,8,10))
    first_frame = qualification_gif_rectangle(indices,2,10;left=1,flags=0xc0,palette=local_colors)
    previous = qualification_gif_rectangle((1,),1,1;top=3)
    next = qualification_gif_rectangle((0,),1,1)
    animation = vcat(header,UInt8[0x21,0xfe,1,0x41,0,0x21,0xf9,4,5,2,0,0,0],first_frame,
        UInt8[0x21,0xf9,4,12,7,0,0,0],previous,next,0x3b)
    sequence = C.eachframe(animation)
    transparent,green,red,black = rgbx(0,0,0,0),rgbx(0,255,0,255),rgbx(255,0,0,255),rgbx(0,0,0,255)
    image = sequence.frames[1].image
    @test all(image[y,1] == transparent for y in 1:10)
    @test all(image[y,x] == (rows[y][x-1] == 1 ? green : transparent) for y in 1:10, x in 2:3)
    @test sequence.frames[2].image[4,1] == red
    @test sequence.frames[3].image[4,1] == transparent
    @test sequence.frames[3].image[1,1] == black
    @test image[1,1] == transparent && image[4,1] == transparent
    @test [f.disposal for f in sequence] == [:keep,:previous,:unspecified]
    @test [f.duration for f in sequence] == [2,7,0] .// 100
    @test_throws "frame limit" C.eachframe(animation;limits=C.CodecLimits(frames=2))
    @test_throws "decoded byte limit" C.eachframe(animation;limits=C.CodecLimits(decoded_bytes=3*10*4*3-1))
    @test_throws C.CodecError C.eachframe(animation[1:end-1])

    no_global = UInt8[codeunits("GIF89a")...,1,0,1,0,0,0,0]
    local_only = qualification_gif_rectangle((1,),1,1;flags=0x80,palette=local_colors)
    @test decodeGIF(vcat(no_global,local_only,0x3b)).frames[1][1] == green
    @test_throws "palette index outside table" decodeGIF(vcat(no_global,next,0x3b))
    @test_throws "Invalid GIF frame dimensions" decodeGIF(vcat(no_global,first_frame,0x3b))
    for (width,bytes,expected) in ((3,UInt8[0x8c,0x0b],[red,red,red]),(4,UInt8[0x44,0x5c],[black,red,black,red]))
        prefix = UInt8[codeunits("GIF89a")...,width,0,1,0,0x80,0,0,0,0,0,255,0,0,
                       0x2c,0,0,0,0,width,0,1,0,0,2,2]
        @test collect(decodeGIF(vcat(prefix,bytes,UInt8[0,0x3b])).frames[1]) == expected
        @test_throws ArgumentError decodeGIF(vcat(prefix,bytes[1:end-1],UInt8[0,0x3b]))
    end
end

"""Qualify each bounded codec against independently encoded images and known samples."""
function test_codec_qualification()
    C = ImageCodecs
    fixture(name) = read(joinpath(@__DIR__,"fixtures","codecs",name))
    @testset "Independent PNG and JPEG qualification" begin
        png = fixture("rgba16.png")
        header = C.inspect_image(png)
        @test (header.format,header.width,header.height,header.bit_depth,header.alpha) ==
            (:png,2,2,16,:straight)
        decoded = C.decode_image(png)
        try
            @test decoded.buffer.owner.bytes == UInt8[128,64,0,128, 0,255,128,255,
                                                      0,0,0,0, 0,1,2,255]
            @test :quantize8 in decoded.report.conversions
            @test :premultiply in decoded.report.conversions
        finally
            close(decoded)
        end

        jpeg = fixture("oriented.jpg")
        test_jpeg_display_dimensions(jpeg)
        header = C.inspect_image(jpeg)
        @test (header.format,header.width,header.height,header.orientation) == (:jpeg,16,8,6)
        decoded = C.decode_image(jpeg)
        try
            metadata = Vellum.ImageStorage.image_metadata(decoded.buffer)
            @test (metadata.width,metadata.height) == (8,16)
            @test decoded.report.orientation_copy_bytes == 16*8*4
            bytes = reshape(decoded.buffer.owner.bytes,4,8,16)
            maximum_error = maximum(abs(Int(bytes[channel,x,y])-(y <= 8 ? 60 : 190))
                                    for y in 1:16, x in 1:8, channel in 1:3)
            @test maximum_error <= 3
            @test all(==(0xff),view(bytes,4,:,:))
        finally
            close(decoded)
        end
        for name in ("profile.png","profile.jpg")
            error = try
                C.inspect_image(fixture(name))
                nothing
            catch caught
                caught
            end
            @test error isa C.CodecError && error.code === :unsupported
        end
        @test_throws C.CodecError C.decode_image(png[1:end-1])
        @test_throws C.CodecError C.decode_image(jpeg[1:end-1])
    end
    @testset "Independent BMP, PPM, QOI and GIF qualification" begin
        test_bmp_scanlines()
        test_qoi_chunks()
        test_ppm_boundaries()
        test_gif_palette_passes()
        opaque = UInt8[255,0,0,255, 0,255,0,255, 0,0,255,255, 64,128,192,255]
        alpha = UInt8[64,128,192,255, 64,32,0,128, 0,255,64,255, 0,0,0,0]
        for (name,format,expected) in (("colors.bmp",:bmp,opaque),("colors.ppm",:ppm,opaque),
                                        ("colors.qoi",:qoi,opaque),("alpha.bmp",:bmp,alpha),
                                        ("alpha.qoi",:qoi,alpha))
            bytes = fixture(name)
            @test C.detect_format(bytes) === format
            decoded = C.decode_image(bytes)
            try
                @test (decoded.source.width,decoded.source.height,decoded.source.bit_depth) == (2,2,8)
                @test decoded.buffer.owner.bytes == expected
            finally
                close(decoded)
            end
            @test_throws C.CodecError C.decode_image(bytes[1:end-4])
        end
        gif = fixture("animation.gif")
        sequence = C.eachframe(gif)
        @test length(sequence) == 2 && sequence.loop_count == 2
        @test [frame.duration for frame in sequence] == [7,13] .// 100
        @test [frame.disposal for frame in sequence] == [:keep,:background]
        @test all(==(rgbx(255,0,0,255)),sequence.frames[1].image)
        @test all(==(rgbx(0,0,255,255)),sequence.frames[2].image)
        @test_throws C.CodecError C.eachframe(gif[1:end-1])
    end
end
