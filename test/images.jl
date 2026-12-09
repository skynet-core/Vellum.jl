import PNGFiles
import ColorTypes
include("codec_qualification.jl")

"""
    test_image_sampling()

Check pixel values for clipped and wrapped sampling, odd-sized reductions,
resizing and tiled downscaling. Exercise smooth masks with empty scanlines.
"""
function test_image_sampling()
    blank = rgbx(0,0,0,0)
    pixel = rgbx(128,64,32,255)
    odd = Image(3,3)
    fill!(odd, pixel)
    reduced = minify_by2(odd)
    @test size(reduced) == (2,2)
    @test [reduced[y,x] for y in 1:2, x in 1:2] ==
        [pixel rgbx(64,32,16,128); rgbx(64,32,16,128) rgbx(32,16,8,64)]
    @test only(minify_by2(Image(1,1), 8)) == blank
    @test_throws ArgumentError sub_image(odd, typemax(Int), 0, 1, 1)
    @test_throws ArgumentError sub_image(odd, 0, -1, 1, 1)
    @test all(iszero, super_image(odd, typemin(Int), 0, 2, 2).data)
    @test opaque_bounds(Image(3,3)) == rect(0,0,0,0)

    row = Image(2,1)
    row[1,1] = rgbx(64,0,0,255)
    row[1,2] = rgbx(0,64,0,255)
    @test get_rgba_smooth(row, -1f0, 0f0) == blank
    @test get_rgba_smooth(row, -1f0, 0f0, true) == row[1,2]
    @test get_rgba_smooth(row, 1.5f0, 0f0) == rgbx(0,32,0,127)
    @test get_rgba_smooth(row, -0.5f0, -0.5f0, true) == rgbx(32,32,0,255)

    source = Image(4,4)
    square = [rgbx(64,0,0,255) rgbx(0,96,0,255);
              rgbx(0,0,128,255) rgbx(160,160,160,255)]
    for y in 1:4, x in 1:4
        source[y,x] = square[cld(y,2),cld(x,2)]
    end
    resized = resize(source,2,2)
    @test [resized[y,x] for y in 1:2, x in 1:2] == square
    tiled = Image(5,3)
    draw_tiled!(tiled, source, scale(Vec2(0.5,0.5)); blendMode=OverwriteBlend)
    @test [tiled[y,x] for y in 1:3, x in 1:5] ==
        [square[mod1(y,2),mod1(x,2)] for y in 1:3, x in 1:5]
    scaled = Image(3,3)
    draw!(scaled, source, translate(Vec2(0.25,0.25)) * scale(Vec2(0.5,0.5));
          blendMode=OverwriteBlend)
    expected = Image(3,3)
    draw!(expected, resized, translate(Vec2(0.25,0.25)); blendMode=OverwriteBlend)
    @test scaled.data == expected.data

    canvas = Image(6,6)
    mask = Image(2,2)
    fill!(canvas, rgbx(64,32,16,128))
    fill!(mask, rgbx(0,0,0,255))
    for position in (Vec2(-9.25,1.25), Vec2(9.25,1.25), Vec2(1.25,9.25), Vec2(-9,1))
        empty = copy(canvas)
        draw!(empty, mask, translate(position); blendMode=MaskBlend)
        @test all(iszero, empty.data)
        unchanged = copy(canvas)
        draw!(unchanged, mask, translate(position); blendMode=OverwriteBlend)
        @test unchanged.data == canvas.data
    end
    masked = copy(canvas)
    draw!(masked, mask, translate(Vec2(1.25,1.25)); blendMode=MaskBlend)
    @test opaque_bounds(masked) == rect(1,1,3,3)
    @test masked[3,3] == canvas[3,3]
    @test masked[1,3] == masked[3,1] == masked[3,5] == masked[5,3] == blank
    multiplied = copy(canvas)
    fill!(mask, rgbx(128,64,32,255))
    draw!(multiplied, mask, translate(Vec2(1.25,1.25)); blendMode=MultiplyBlend)
    @test multiplied[3,3] == rgbx(95,39,17,255)
end

"""
    test_image_effect_edges()

Check opacity, inversion, blur boundary color overloads and unshifted shadows
with independently specified premultiplied pixels.
"""
function test_image_effect_edges()
    blank = rgbx(0,0,0,0)
    pixels = Image(3,1)
    pixels[1,2] = rgbx(128,64,0,128)
    pixels[1,3] = rgbx(255,255,255,255)
    inverted = copy(pixels)
    invert!(inverted)
    @test [inverted[1,x] for x in 1:3] ==
        [rgbx(255,255,255,255),rgbx(63,95,127,127),blank]
    cleared = copy(pixels)
    apply_opacity!(cleared, 0)
    @test all(iszero, cleared.data)
    for color in (rgb(24,72,128), rgba(24,72,128,160))
        typed, premultiplied = copy(pixels), copy(pixels)
        blur!(typed, 1f0, color)
        blur!(premultiplied, 1f0, rgbx(color))
        @test typed.data == premultiplied.data
        @test typed.data != pixels.data
    end
    for color in (rgb(96,64,32), rgba(96,64,32,255))
        shaded = Vellum.shadow(pixels, Vec2(0,0), 0, 0, color)
        @test [shaded[1,x] for x in 1:3] ==
            [blank,rgbx(48,32,16,128),rgbx(96,64,32,255)]
    end
    @test [pixels[1,x] for x in 1:3] == [blank,rgbx(128,64,0,128),rgbx(255,255,255,255)]
end

function test_images()
    @testset "Pixels, compositing, and transforms" begin
        im = new_image(5, 3)
        @test size(im) == (3, 5)
        @test axes(im) == (1:3, 1:5)
        @test all(p -> p == rgbx(0, 0, 0, 0), im)
        @test_throws ArgumentError Image(0, 1)
        @test_throws ArgumentError Image(2, 1, zeros(UInt8, 7))
        @test_throws ArgumentError Image(typemax(Int), 2)
        @test_throws BoundsError im[0]
        @test_throws BoundsError im[4, 1]
        for (i, a) in enumerate(UInt8[0, 1, 63, 128, 255])
            c = rgba(255, 0, 0, a)
            set_color!(im, i, 2, c)
            @test im[2, i] == im[i+5] == rgbx(a, 0, 0, a)
            @test rgbx(to_straight_alpha(im[i+5])) == im[i+5]
        end
        for transform! in (flip_horizontal!, flip_vertical!)
            d = copy(im)
            transform!(d)
            transform!(d)
            @test d.data == im.data
        end
        @test rotate_90(rotate_90(rotate_90(rotate_90(im)))).data == im.data
        @test sub_image(super_image(im, -2, -1, 9, 6), 2, 1, 5, 3).data == im.data
        @test minify_by2(magnify_by2(im)).data == im.data
        @test resize(im, 5, 3).data == im.data
        @test diff(im, copy(im))[1] == 0
        @test opaque_bounds(im) == rect(1, 1, 4, 1)
        @test_throws ArgumentError blender(BlendMode(-1))
        @test_throws ArgumentError blender(BlendMode(20))
        for mode in (NormalBlend, DarkenBlend, MultiplyBlend, ColorBurnBlend, LightenBlend,
                     ScreenBlend, ColorDodgeBlend, OverlayBlend, SoftLightBlend, HardLightBlend,
                     DifferenceBlend, ExclusionBlend, HueBlend, SaturationBlend, ColorBlend,
                     LuminosityBlend, MaskBlend, SubtractMaskBlend, ExcludeMaskBlend)
            for a in (0, 80, 255), b in (0, 192, 255)
                result = blender(mode)(rgbx(rgba(39, 171, 70, a)), rgbx(rgba(201, 58, 17, b)))
                @test max(result.r,result.g,result.b) <= result.a
            end
        end
        for op in (blur!, spread!, apply_opacity!)
            d = copy(im)
            op(d, op === apply_opacity! ? 1 : 0)
            @test d.data == im.data
        end
        m = translate(Vec2(3, -2)) * rotate(0.3) * scale(Vec2(2, 4))
        v = inverse(m) * (m * Vec2(4, 9))
        @test v.x ≈ 4 && v.y ≈ 9
    end

    @testset "Image sampling and mask clipping" test_image_sampling()
    @testset "Premultiplied image effects" test_image_effect_edges()
    @testset "Paint parsing, coverage and ownership" check_paint_contract()

    @testset "Gradient masks match separate sampling and compositing" begin
        shapes = ((Vellum.LinearGradientPaint,[Vec2(1,1),Vec2(7,1)]),
                  (Vellum.LinearGradientPaint,[Vec2(1,1),Vec2(1,8)]),
                  (Vellum.LinearGradientPaint,[Vec2(1,1),Vec2(7,8)]),
                  (Vellum.RadialGradientPaint,[Vec2(3,3),Vec2(7,3),Vec2(3,5)]),
                  (Vellum.AngularGradientPaint,[Vec2(2.5,2.5),Vec2(7,3),Vec2(3,5)]))
        path = parse_path("M1 1 L8 2 L6 9 Z")
        mask = Image(10,10)
        fillPath(mask,path,Paint("white"))
        for (kind,handles) in shapes, mode in (NormalBlend,OverwriteBlend,MultiplyBlend), alpha in (1f0,0.4f0)
            paint = new_paint(kind)
            paint.gradientHandlePositions = handles
            paint.gradientStops = [color_stop(rgba(255,0,0,255),0f0),color_stop(rgba(0,0,255,128),1f0)]
            samples = Image(10,10)
            Vellum.fillGradient(samples,paint)
            @test length(unique(collect(samples))) > 2
            cut = copy(mask)
            apply_opacity!(cut,alpha)
            draw(samples,cut;blendMode=MaskBlend)
            expected = Image(10,10)
            fill!(expected,rgba(30,48,60,255))
            actual = copy(expected)
            draw(expected,samples;blendMode=mode)
            paint.opacity,paint.blendMode = alpha,mode
            fillPath(actual,path,paint)
            @test actual.data == expected.data
            @test paint.opacity == alpha
        end
    end

    @testset "Codecs and file dispatch" begin
        C = ImageCodecs
        registry = C.CodecRegistry(C.CodecProvider[])
        calls = Int[]
        probe = prefix -> begin
            push!(calls,length(prefix))
            return prefix == UInt8[0x56,0x31]
        end
        header = (io,limits,cancelled) -> C.ImageHeader(1,1,:sample,:rgba,8,:straight,:srgb,:declared,1)
        decoder = (data,header,limits,cancelled) -> Image(1,1,copy(data[3:6]))
        provider = C.CodecProvider(:example,:sample,Returns(true),header,decoder,nothing;probe,probe_bytes=2)
        C.register_provider!(registry,provider)
        data = UInt8[0x56,0x31,4,3,2,255]
        @test C.inspect_image(data;registry).format == :sample
        decoded = C.decode_image(IOBuffer(data);registry)
        try
            @test decoded.buffer.owner.bytes == data[3:6]
        finally
            close(decoded)
        end
        @test calls == [2,2]
        @test_throws C.CodecError C.detect_format(data;registry,limits=C.CodecLimits(header_bytes=1))
        @test last(calls) == 1
        extra = C.CodecProvider(:another,:conflict,Returns(true),header,decoder,nothing;probe,probe_bytes=2)
        C.register_provider!(registry,extra)
        @test_throws C.CodecError C.detect_format(data;registry)
        @test C.inspect_image(data;registry,format=:sample).format == :sample
        @test_throws C.CodecError C.CodecProvider(:example,:invalid,Returns(true),header,decoder,nothing;probe)
        im = Image(17, 9)
        for y in 1:im.height, x in 1:im.width
            im[y, x] = rgbx(rgba(9x, 23y, x*y, mod(3x+7y, 256)))
        end
        mktempdir() do dir
            for (fmt, ext) in ((PngFormat,"png"),(QoiFormat,"qoi"),(BmpFormat,"bmp"),(PpmFormat,"ppm"),(WebpFormat,"webp"))
                original = copy(im)
                if fmt == PpmFormat
                    original.data[4:4:end] .= 255
                end
                path = joinpath(dir, "roundtrip."*ext)
                write_file!(original, path)
                @test read_image_dimensions(path) == (17, 9)
                @test read_image(path).data == original.data
                bytes = read(path)
                result = ImageCodecs.decode_image(IOBuffer(bytes))
                try
                    @test result.report.encoded_buffer_bytes == length(bytes)
                    @test result.source.format == Symbol(ext)
                    @test result.report.owned_pixel_bytes == length(original.data)
                finally
                    close(result)
                end
                @test_throws ImageCodecs.CodecError ImageCodecs.decode_image(bytes; limits=ImageCodecs.CodecLimits(pixels=1))
            end
            name = joinpath(dir, "output.png")
            @test savepng(name,im) == name
            @test decode_base64("data:image/png;base64,"*encode_base64(im)).data == im.data
            @test_throws ArgumentError decode_base64("====")
            @test_throws ArgumentError write_file!(im,joinpath(dir,"unknown.xyz"))
        end
        opaque = Image(16,16)
        fill!(opaque,rgb(64,64,64))
        jpeg = encode_jpeg(opaque)
        @test decode_jpeg_dimensions(jpeg) == (16,16)
        @test abs(Int(decode_jpeg(jpeg)[1].r)-64) <= 2
        gif = base64decode("R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAkQBADs=")
        @test decode_gif_dimensions(gif) == (1,1)
        @test decode_image(gif)[1] == rgbx(0,0,0,255)
        @test isnothing(C.eachframe(gif).loop_count)
        animation = UInt8[codeunits("GIF89a")...,2,0,1,0,0x80,0,0,0,0,0,255,255,255,
                          0x21,0xff,11,codeunits("NETSCAPE2.0")...,3,1,2,0,0]
        for (x,disposal,delay) in ((0,1,3),(1,3,7),(0,2,11),(1,1,13))
            # Each 1x1 subimage contains one white pixel (GIF LZW clear, index 1, end).
            append!(animation,UInt8[0x21,0xf9,4,disposal<<2,delay,0,0,0,
                                    0x2c,x,0,0,0,1,0,1,0,0,2,2,0x4c,0x01,0])
        end
        push!(animation,0x3b)
        sequence = C.eachframe(IOBuffer(animation))
        @test length(sequence) == 4
        @test sequence.loop_count == 2
        @test [f.duration for f in sequence] == [3,7,11,13] .// 100
        @test [f.disposal for f in sequence] == [:keep,:previous,:background,:keep]
        @test [(f.image[1].r,f.image[2].r) for f in sequence] == [(255,0),(255,255),(255,0),(0,255)]
        @test_throws C.CodecError C.eachframe(animation;limits=C.CodecLimits(frames=3))
        @test_throws C.CodecError C.eachframe(animation;limits=C.CodecLimits(decoded_bytes=31))
        @test_throws C.CodecError C.eachframe(jpeg)
        @test_throws C.CodecError C.eachframe(animation;cancelled=Returns(true))
        test_webp(im)
        test_tiff_pages()
        test_external_codec()
        test_codec_qualification()
    end
end

"""
    check_paint_contract()

Verify exact color parsing, clipped periodic image pixels and invalid-paint rollback.
"""
function check_paint_contract()
    @test Paint("  #F3AC8E  ").color == rgba(243,172,142,255)
    @test Paint("rgb( 255, 127.5, -1 )").color == rgba(255,128,0,255)
    @test Paint("rgba(255,128,16,0.5)").color == rgba(255,128,16,128)
    @test Paint(rgb(12,34,56)).color == rgba(12,34,56,255)
    @test convert(Paint,rgb(12,34,56)).color == rgba(12,34,56,255)
    @test color_stop(rgb(12,34,56),0.25f0).color == rgba(12,34,56,255)
    @test_throws ArgumentError convert(Paint,missing)
    for malformed in ("", "#2G0", "#1234", "rgb()", "rgb(1,2,3", "rgba(1,2,3)",
                      "rgbaX(0,0,0,0)", "rgbX(0,0,0)", "aébc", "rgba(1,2,3,éé)",
                      "rgb(12é,3,4)", "rgba(é,1,2,0.5)")
        @test_throws ArgumentError Vellum.parseHtmlColor(malformed)
        @test_throws ArgumentError Paint(malformed)
    end

    tile = Image(2,2,UInt8[255,0,0,255, 0,255,0,255, 0,0,255,255, 255,255,255,255])
    stamp = Paint(TiledImagePaint)
    stamp.image = tile
    path = parse_path("M0 0H4V4H0Z")
    actual = Image(6,6)
    fill_path!(actual,path,stamp)
    for y in 1:6, x in 1:6
        expected = x <= 4 && y <= 4 ? tile[mod1(y,2),mod1(x,2)] : rgbx(0,0,0,0)
        @test actual[y,x] == expected
    end
    @test stamp.image === tile
    @test stamp.opacity == 1f0
    before = copy(actual.data)
    @test_throws ArgumentError fill_path!(actual,path,Paint(Vellum.PaintKind(99)))
    @test_throws ArgumentError Vellum.fillGradient(actual,stamp)
    for (kind,handles) in ((LinearGradientPaint,[Vec2(0,0),Vec2(3,0)]),
                           (RadialGradientPaint,[Vec2(0,0),Vec2(3,0),Vec2(0,3)]),
                           (AngularGradientPaint,[Vec2(0,0),Vec2(3,0),Vec2(0,3)]))
        transparent = Paint(kind)
        transparent.gradientHandlePositions = handles
        transparent.gradientStops = [color_stop("blue",0f0),color_stop("red",1f0)]
        transparent.opacity = 0f0
        Vellum.fillGradient(actual,transparent)
        @test actual.data == before
    end
    @test actual.data == before
end

"""Register PNGFiles directly and read the default first frame of an independent APNG."""
function test_external_codec()
    @testset "Third-party codec and capability reporting" begin
        C = ImageCodecs
        path = joinpath(@__DIR__,"fixtures","codec-first-frame.png")
        bytes = read(path)
        calls = Ref(0)
        function inspect(io,limits,cancelled)
            read(io,16) == UInt8[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a,
                                0,0,0,13,0x49,0x48,0x44,0x52] || error("invalid IHDR")
            width,height = Int(ntoh(read(io,UInt32))),Int(ntoh(read(io,UInt32)))
            read(io,UInt8) == 8 && read(io,UInt8) == 2 || error("expected RGB8")
            return C.ImageHeader(width,height,:png,:rgb,8,:none,:srgb,:assumed,1)
        end
        function decode(data,header,limits,cancelled)
            calls[] += 1
            pixels = PNGFiles.load(IOBuffer(data))
            image = Image(header.width,header.height)
            for y in axes(pixels,1), x in axes(pixels,2)
                p = pixels[y,x]
                r,g,b = map(c -> round(Int,255*Float64(c)),
                            (ColorTypes.red(p),ColorTypes.green(p),ColorTypes.blue(p)))
                image[y,x] = rgbx(r,g,b,255)
            end
            return image
        end
        external = C.CodecProvider(:external_pngfiles,:png,Returns(true),inspect,decode,nothing;
            read_bit_depths=(8,),write_bit_depths=())
        registry = C.CodecRegistry([external])
        capabilities = only(C.providers(registry))
        @test capabilities.name === :external_pngfiles
        @test capabilities.available && capabilities.inspect && capabilities.decode
        @test !(capabilities.encode || capabilities.sequence || capabilities.pages || capabilities.tiles)
        @test capabilities.read_bit_depths == (8,) && capabilities.write_bit_depths == ()
        @test C.detect_format(bytes;registry) === :png
        @test_throws C.CodecError C.detect_format(bytes;registry,limits=C.CodecLimits(header_bytes=7))
        @test C.inspect_image(path;registry).width == 2
        io = IOBuffer(bytes)
        @test C.inspect_image(io;registry).height == 2
        @test position(io) == 26 && isopen(io)
        @test_throws C.CodecError C.inspect_image(IOBuffer(bytes);registry,limits=C.CodecLimits(header_bytes=25))
        @test_throws C.CodecError C.read_image(path;registry,limits=C.CodecLimits(encoded_bytes=length(bytes)-1))
        @test_throws C.CodecError C.decode_image(IOBuffer(bytes);registry,limits=C.CodecLimits(decoded_bytes=15))
        @test_throws C.CodecError C.decode_image(bytes;registry,limits=C.CodecLimits(pixels=3))
        @test calls[] == 0
        for image in (C.read_image(path;registry),C.decode_image(IOBuffer(bytes);registry))
            try
                @test image.buffer.owner.bytes == repeat(UInt8[255,0,0,255],4)
                @test image.report.encoded_buffer_bytes == length(bytes)
            finally
                close(image)
            end
        end
        @test calls[] == 2

        builtin = Dict(record.format => record for record in C.providers())
        @test builtin[:tiff].inspect_pages && builtin[:tiff].pages && !builtin[:tiff].tiles
        @test builtin[:tiff].read_bit_depths == (8,16)
        @test builtin[:gif].sequence && !builtin[:gif].pages && !builtin[:gif].encode
        @test builtin[:png].inspect && builtin[:png].encode && builtin[:png].write_bit_depths == (8,)
        @test_throws C.CodecError C.inspect_pages(bytes;registry)
        @test_throws C.CodecError C.decode_page(bytes,1;registry)
        @test_throws C.CodecError C.CodecProvider(:bad,:png,Returns(true),inspect,decode,nothing;
            read_bit_depths=(0,))
        @test_throws C.CodecError C.CodecProvider(:bad,:png,Returns(true),nothing,decode,nothing)
    end
end

"""Check independent TIFF fixtures, page selection, orientation and resource limits."""
function test_tiff_pages()
    @testset "Bounded multipage TIFF" begin
        C = ImageCodecs
        first_pixels = UInt8[255,0,0,255, 0,255,0,255]
        rotated_pixels = UInt8[0,0,255,255, 128,0,0,128, 64,0,64,64,
                               0,255,0,255, 0,0,0,255, 0,0,0,0]
        for name in ("pages-packbits.tiff","pages-uncompressed.tiff")
            path = joinpath(@__DIR__,"fixtures",name)
            bytes = read(path)
            @test C.detect_format(bytes) === :tiff
            headers = C.inspect_pages(path)
            @test [(p.width,p.height,p.channels,p.alpha,p.orientation) for p in headers] ==
                [(2,1,:rgb,:none,1),(3,2,:rgba,:straight,6)]
            @test C.inspect_image(bytes) == headers[1]
            @test C.inspect_pages(bytes) == headers
            prefixed = IOBuffer(vcat(UInt8[1,2,3],bytes))
            seek(prefixed,3)
            @test C.inspect_pages(prefixed) == headers
            @test position(prefixed) == 3
            open(path) do stream
                @test C.inspect_pages(stream) == headers
                @test position(stream) == 0
                second = C.decode_page(stream,2;limits=C.CodecLimits(decoded_bytes=48))
                try
                    @test position(stream) == 0 && isopen(stream)
                    @test second.source == headers[2]
                    metadata = Vellum.ImageStorage.image_metadata(second.buffer)
                    @test (metadata.width,metadata.height) == (2,3)
                    @test second.buffer.owner.bytes == rotated_pixels
                    @test second.report.conversions == (:orientation,:premultiply)
                    @test 0 < second.report.encoded_buffer_bytes < length(bytes)
                finally
                    close(second)
                end
                @test_throws C.CodecError C.decode_page(stream,2;limits=C.CodecLimits(decoded_bytes=47))
                @test position(stream) == 0
            end
            for first in (C.decode_image(bytes),C.read_page(path,1))
                try
                    @test first.buffer.owner.bytes == first_pixels
                finally
                    close(first)
                end
            end
            @test_throws C.CodecError C.inspect_pages(bytes;limits=C.CodecLimits(frames=1))
            @test_throws C.CodecError C.inspect_pages(bytes;limits=C.CodecLimits(header_bytes=16))
            @test_throws C.CodecError C.inspect_pages(bytes;limits=C.CodecLimits(pixels=4))
            @test_throws C.CodecError C.decode_page(bytes,0)
            @test_throws C.CodecError C.decode_page(bytes,true)
            @test_throws C.CodecError C.decode_page(bytes,3)
            @test_throws C.CodecError C.decode_page(bytes,2;limits=C.CodecLimits(encoded_bytes=length(bytes)-1))
            @test_throws C.CodecError C.decode_page(bytes,2;cancelled=Returns(true))
            @test_throws C.CodecError C.inspect_pages(bytes[1:10])
        end
        gray = C.read_page(joinpath(@__DIR__,"fixtures","page-gray16.tiff"),1)
        try
            @test gray.source.bit_depth == 16
            @test gray.buffer.owner.bytes == UInt8[0,0,0,255, 128,128,128,255, 255,255,255,255]
            @test gray.report.conversions == (:quantize8,)
        finally
            close(gray)
        end
        malformed = read(joinpath(@__DIR__,"fixtures","pages-packbits.tiff"))
        first_directory = Int(ntoh(reinterpret(UInt32,malformed[5:8])[1]))
        count = Int(ntoh(reinterpret(UInt16,malformed[first_directory+1:first_directory+2])[1]))
        next_pointer = first_directory+2+count*12
        cyclic = copy(malformed)
        cyclic[next_pointer+1:next_pointer+4] .= cyclic[5:8]
        @test_throws C.CodecError C.inspect_pages(cyclic)
        # The independent fixture stores its first PackBits strip immediately after the header.
        malformed[9] = 0x7f
        @test_throws C.CodecError C.decode_page(malformed,1)
        second = C.decode_page(malformed,2)
        try
            @test second.buffer.owner.bytes == rotated_pixels
        finally
            close(second)
        end
    end
end

"""Verify lossless and lossy still images, bounded RIFF inspection, and independently composited animation frames."""
function test_webp(image)
    C = ImageCodecs
    @testset "WebP still images and composited animation" begin
        p = only(filter(p->p.format===:webp,C.providers()))
        @test p.available && p.decode && p.encode && p.sequence

        lossless = encode_webp(image)
        @test decode_webp(lossless).data == image.data
        @test C.encode_image(image;format=:webp).bytes == lossless
        @test C.inspect_image(lossless).alpha === :straight
        @test C.inspect_image(lossless).orientation == 1
        still = C.eachframe(lossless)
        @test length(still)==1 && still.loop_count===nothing && first(still).disposal===:unspecified
        @test first(still).duration == 0 && first(still).image.data == image.data
        lossy_alpha = encode_webp(image;quality=89)
        @test decode_webp(lossy_alpha).data[4:4:end] == image.data[4:4:end]
        @test_throws C.CodecError encode_webp(image;quality=101)

        # Reference pixels for an opaque 9×7 VP8 image decoded independently in ImageMagick.
        source = base64decode("UklGRj4AAABXRUJQVlA4IDIAAADQAQCdASoJAAcAAMAQJaACdLoB+AADsAD+9L7v/xlT4kL8SF/4yp/7O79O79O7+98AAA==")
        @test decode_webp_dimensions(source)==(9,7)
        @test C.inspect_image(source).alpha===:none
        raster = decode_webp(source)
        reference = [x>6 || (y==7 && x<=4) ? rgbx(48,105,193,255) : rgbx(48,104,195,255)
                     for y in 1:7, x in 1:9]
        @test all(raster[y,x] == reference[y,x] for y in 1:7, x in 1:9)
        output = decode_webp(encode_webp(decode_webp(source);quality=90))
        @test maximum(abs.(Int.(output.data).-Int.(decode_webp(source).data)))<=4
        # The header reader can stop before compressed data arrives.
        io = IOBuffer(source[1:30])
        @test C.inspect_image(io;format=:webp,limits=C.CodecLimits(header_bytes=30)).width==9
        @test isopen(io) && position(io)==30

        # webpmux assembled three independent lossless images. ImageMagick's
        # coalesced RGBA reference rounds the half-alpha green overlap to (127,128,0).
        anim = base64decode("UklGRrQAAABXRUJQVlA4WAoAAAASAAAAAwAAAQAAQU5JTQYAAAAAAAAAAwBBTk1GKAAAAAAAAAAAAAMAAAEAABMAAAJWUDhMDwAAAC8DQAAABxD9j/4HIqL/AQBBTk1GKAAAAAEAAAAAAAEAAAEAACUAAAFWUDhMDwAAAC8BQAAQB9D/iAIGIqL/AQBBTk1GKAAAAAAAAAAAAAAAAAEAACoAAAJWUDhMDwAAAC8AQAAABxDR//4HIqL/AQA=")
        seq = C.eachframe(IOBuffer(anim))
        @test length(seq)==3 && seq.loop_count==3
        @test [f.duration for f in seq] == [19,37,42] .// 1000
        @test [f.disposal for f in seq] == [:keep,:background,:keep]
        red,blue,clear = rgbx(255,0,0,255),rgbx(0,0,255,255),rgbx(0,0,0,0)
        a,b,c = (f.image for f in seq)
        @test all(==(red),a)
        @test decode_image(anim).data == a.data
        decoded = C.decode_image(anim)
        try
            @test decoded.buffer.owner.bytes == a.data
            @test :first_frame in decoded.report.conversions
        finally
            close(decoded)
        end
        for y in 1:2
            @test all(x->b[y,x]==red,1:2)
            pixel = b[y,3]
            @test pixel==b[y,4] && pixel.b==0 && pixel.a==255
            @test abs(Int(pixel.r)-127)<=1 && abs(Int(pixel.g)-128)<=1
            @test [c[y,x] for x in 1:4] == [blue,red,clear,clear]
        end
        c[1] = clear
        @test a[1] == b[1] == red
        @test_throws C.CodecError C.eachframe(anim;limits=C.CodecLimits(frames=2))
        @test_throws C.CodecError C.eachframe(anim;limits=C.CodecLimits(decoded_bytes=95))
        @test_throws C.CodecError C.decode_image(source;limits=C.CodecLimits(encoded_bytes=length(source)-1))
        @test_throws C.CodecError C.inspect_image(source;limits=C.CodecLimits(header_bytes=29))
        @test_throws C.CodecError C.eachframe(anim;cancelled=Returns(true))
        for data in (anim[1:end-1],vcat(source,0x00),source[1:20])
            @test_throws C.CodecError C.decode_image(data)
        end
        flagged = copy(anim)
        flagged[21] |= 0x20
        @test_throws C.CodecError C.inspect_image(flagged)
        wrong_type = copy(source)
        wrong_type[13:16] .= codeunits("JUNK")
        @test_throws C.CodecError C.inspect_image(wrong_type)
        extra_metadata = vcat(source,codeunits("EXIF"),zeros(UInt8,4))
        extra_metadata[5:8] .= reinterpret(UInt8,[htol(UInt32(length(extra_metadata)-8))])
        @test_throws C.CodecError C.decode_image(extra_metadata)
        test_webp_exif(source,reference,anim,b)
        test_webp_icc(anim,b)
    end
end

"""Construct a padded RIFF chunk for metadata tests."""
function webp_test_chunk(tag,bytes)
    size = reinterpret(UInt8,[htol(UInt32(length(bytes)))])
    return vcat(codeunits(tag),size,bytes,isodd(length(bytes)) ? UInt8[0] : UInt8[])
end

"""Prefix WebP RIFF magic and exact size for a sequence of fixture chunks."""
function webp_test_riff(chunks)
    size = reinterpret(UInt8,[htol(UInt32(length(chunks)+4))])
    return vcat(codeunits("RIFF"),size,codeunits("WEBP"),chunks)
end

"""A raw TIFF IFD0 containing EXIF orientation 6 and no next directory."""
webp_test_orientation() = UInt8[0x49,0x49,42,0,8,0,0,0,1,0,0x12,0x01,3,0,1,0,0,0,6,0,0,0,0,0,0,0]

"""Check EXIF after the compressed payload in independent still and animation fixtures."""
function test_webp_exif(source,reference,anim,second_frame)
    C = ImageCodecs
    chunk,riff = webp_test_chunk,webp_test_riff
    raw = webp_test_orientation()
    prefixed = vcat(codeunits("Exif\0\0"),raw)
    header = chunk("VP8X",UInt8[0x08,0,0,0,8,0,0,6,0,0])
    for metadata in (raw,prefixed)
        tagged = riff(vcat(header,source[13:end],chunk("EXIF",metadata)))
        inspected = C.inspect_image(tagged)
        @test (inspected.width,inspected.height,inspected.orientation) == (9,7,6)
        @test decode_webp_dimensions(tagged) == (7,9)
        pixels = decode_webp(tagged)
        @test all(pixels[x,8-y] == reference[y,x] for y in 1:7, x in 1:9)
        decoded = C.decode_image(tagged)
        try
            @test decoded.buffer.owner.bytes == pixels.data
            @test decoded.report.orientation_copy_bytes == 9*7*4
            @test :orientation in decoded.report.conversions
        finally
            close(decoded)
        end
        @test only(C.eachframe(tagged).frames).image.data == pixels.data
        @test_throws C.CodecError C.inspect_image(tagged;limits=C.CodecLimits(header_bytes=40))
        @test_throws C.CodecError C.decode_image(tagged;limits=C.CodecLimits(decoded_bytes=2*9*7*4-1))
    end
    @test_throws C.CodecError C.inspect_image(riff(vcat(header,source[13:end])))
    @test_throws C.CodecError C.inspect_image(riff(vcat(header,source[13:end],chunk("EXIF",raw[1:12]))))
    @test_throws C.CodecError C.inspect_image(riff(vcat(header,source[13:end],chunk("EXIF",raw),chunk("EXIF",raw))))

    extended = copy(anim[13:end])
    extended[9] |= 0x08
    tagged_anim = riff(vcat(extended,chunk("EXIF",raw)))
    rotated = C.eachframe(tagged_anim;limits=C.CodecLimits(decoded_bytes=128))
    @test rotated.loop_count == 3
    @test [f.duration for f in rotated] == [19,37,42] .// 1000
    @test size(rotated.frames[2].image) == (4,2)
    @test all(rotated.frames[2].image[x,3-y] == second_frame[y,x] for y in 1:2, x in 1:4)
    @test decode_webp(tagged_anim).data == first(rotated).image.data
    @test_throws C.CodecError C.eachframe(tagged_anim;limits=C.CodecLimits(decoded_bytes=127))
end

"""Compare RGB-profile still and animated WebP to reference sRGB pixels."""
function test_webp_icc(anim,second_frame)
    C = ImageCodecs
    path = joinpath(@__DIR__,"fixtures","webp-linear-icc.webp")
    data = read(path)
    header = C.inspect_image(path)
    @test header.color_space === :icc && header.color_source === :icc
    expected = UInt8[137,188,225,255, 94,69,0,128, 0,255,137,255, 0,0,0,0]
    result = C.read_image(path)
    try
        @test maximum(abs.(Int.(result.buffer.owner.bytes).-Int.(expected))) <= 1
        @test result.buffer.owner.bytes[4:4:end] == expected[4:4:end]
        @test Vellum.ImageStorage.image_metadata(result.buffer).color_space === :srgb
        @test :icc_to_srgb in result.report.conversions
        @test decode_webp(data).data == result.buffer.owner.bytes
        @test only(C.eachframe(data).frames).image.data == result.buffer.owner.bytes
    finally
        close(result)
    end
    @test_throws C.CodecError C.inspect_image(data;limits=C.CodecLimits(header_bytes=40))
    corrupt = copy(data)
    corrupt[75] = 0x00 # First byte of ICC profile magic.
    @test_throws C.CodecError C.inspect_image(corrupt)

    combined = copy(data[13:end])
    combined[9] |= 0x08
    combined = webp_test_riff(vcat(combined,webp_test_chunk("EXIF",webp_test_orientation())))
    oriented = decode_webp(combined)
    rotated = expected[vcat(9:12,1:4,13:16,5:8)]
    @test maximum(abs.(Int.(oriented.data).-Int.(rotated))) <= 1

    # Reuse the synthetic profile with independently encoded, composited animation frames.
    profile_size = Int(ltoh(reinterpret(UInt32,data[35:38])[1]))
    profile_chunk = data[31:38+profile_size+isodd(profile_size)]
    extended = copy(anim[13:30])
    extended[9] |= 0x20
    tagged = webp_test_riff(vcat(extended,profile_chunk,anim[31:end]))
    sequence = C.eachframe(tagged)
    @test sequence.loop_count == 3
    @test [frame.duration for frame in sequence] == [19,37,42] .// 1000
    @test [frame.disposal for frame in sequence] == [:keep,:background,:keep]
    original = second_frame[1,3]
    converted = sequence.frames[2].image[1,3]
    @test original.r < converted.r && original.g < converted.g
    @test abs(Int(converted.r)-187) <= 1 && abs(Int(converted.g)-188) <= 1
    @test converted.b == original.b && converted.a == original.a
    @test_throws C.CodecError C.inspect_image(webp_test_riff(vcat(extended,profile_chunk,profile_chunk,anim[31:end])))
end
