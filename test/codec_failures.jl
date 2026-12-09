"""A stream that accepts no bytes and returns no data despite reporting that it is open."""
struct StalledCodecIO <: IO end
Base.eof(::StalledCodecIO) = false
Base.read(::StalledCodecIO,::Integer) = UInt8[]
Base.write(::StalledCodecIO,::Vector{UInt8}) = 0

"""Check public provider rejection and release of already allocated page output."""
function test_codec_page_failures()
    C = ImageCodecs
    S = Vellum.ImageStorage
    header = C.ImageHeader(2,1,:fixture_page,:rgba,8,:premultiplied,:srgb,:declared,1)
    available,abort = Ref(true),Ref(false)
    mode = Ref(:valid)
    released = Ref(0)
    calls = Ref(0)
    function inspect_pages_fixture(io,limits,cancelled)
        read(io,UInt8) == 0x2a || error("invalid fixture directory")
        mode[] === :empty_directory && return C.ImageHeader[]
        [header,header]
    end
    function decode_page_fixture(input,page,limits,cancelled)
        calls[] += 1
        mode[] === :wrong_result && return header
        width = mode[] === :wrong_shape ? 1 : 2
        bytes = repeat(UInt8[90,140,200,255],width)
        buffer = GC.@preserve bytes S.wrap_pointer(pointer(bytes),length(bytes),S.PixelDescriptor(width,1);
            owner=bytes,release=_ -> released[] += 1)
        mode[] === :cancelled_after_decode && (abort[] = true)
        return C.DecodedImage(buffer,header,(fixture=true,))
    end
    provider = C.CodecProvider(:pages,:fixture_page,() -> available[],nothing,nothing,nothing;
        inspect_pages=inspect_pages_fixture,decode_page=decode_page_fixture,
        probe=p -> p == UInt8[0x2a],probe_bytes=1,read_bit_depths=(8,))
    registry = C.CodecRegistry([provider])
    bytes = UInt8[0x2a,0x00]
    input = IOBuffer(UInt8[0,bytes...])
    seek(input,1)
    @test length(C.inspect_pages(input;registry)) == 2
    @test position(input) == 1
    @test_throws "page limit exceeded" C.inspect_pages(input;registry,limits=C.CodecLimits(frames=1))
    @test position(input) == 1
    mode[] = :empty_directory
    @test_throws "expected page headers" C.inspect_pages(input;registry)
    @test position(input) == 1
    @test_throws "invalid fixture directory" C.inspect_pages(IOBuffer(UInt8[0]);registry,format=:fixture_page)
    @test_throws "pages are numbered from one" C.decode_page(bytes,true;registry)
    @test_throws "page limit exceeded" C.decode_page(bytes,2;registry,limits=C.CodecLimits(frames=1))
    @test_throws "encoded byte limit exceeded" C.decode_page(input,1;registry,limits=C.CodecLimits(encoded_bytes=1))
    @test position(input) == 1
    available[] = false
    @test_throws "page provider is unavailable" C.decode_page(bytes,1;registry)
    @test calls[] == 0
    available[] = true

    mode[] = :wrong_result
    @test_throws "expected a decoded page" C.decode_page(bytes,1;registry)
    mode[] = :wrong_shape
    @test_throws "invalid decoded page shape or storage" C.decode_page(input,1;registry)
    @test released[] == 1 && position(input) == 1
    mode[] = :cancelled_after_decode
    @test_throws "codec operation cancelled" C.decode_page(input,2;registry,cancelled=() -> abort[])
    @test released[] == 2 && position(input) == 1
    abort[] = false
    mode[] = :valid
    image = C.decode_page(input,2;registry)
    try
        @test S.with_pixels(l -> S.read_channel(l,1,2,3),image.buffer) == 200
        @test released[] == 2 && position(input) == 1
    finally
        close(image)
    end
    @test released[] == 3
end

"""Keep the previous destination across codec failure, cancellation and output limits."""
function test_codec_write_failures()
    C = ImageCodecs
    mode = Ref(:valid)
    cancelled = Ref(false)
    calls = Ref(0)
    function encode_fixture(image,options)
        calls[] += 1
        mode[] === :wrong_type && return nothing
        mode[] === :empty && return UInt8[]
        mode[] === :exception && error("encoder callback failed")
        mode[] === :cancelled && (cancelled[] = true)
        return UInt8[0xab,0xcd]
    end
    provider = C.CodecProvider(:writer,:fixture_write,Returns(true),nothing,nothing,encode_fixture)
    registry = C.CodecRegistry([provider])
    image = Image(1,1)
    image[1,1] = rgbx(15,30,45,255)
    @test_throws "input IO made no progress" C.decode_image(StalledCodecIO();format=:fixture_write,registry)
    @test_throws "positive machine-sized integers" C.CodecLimits(encoded_bytes=false)
    @test_throws "cancellation callback must return Bool" C.encode_image(image;format=:fixture_write,registry,cancelled=Returns(0))
    @test calls[] == 0
    mktempdir() do dir
        path = joinpath(dir,"previous.bin")
        write(path,"previous")
        for (state,message) in ((:wrong_type,"encoder must return bytes"),(:empty,"empty payload"),
                                (:exception,"encoder callback failed"),(:cancelled,"codec operation cancelled"))
            mode[] = state
            @test_throws message C.write_image(path,image;format=:fixture_write,registry,cancelled=() -> cancelled[])
            @test read(path,String) == "previous"
            @test readdir(dir) == ["previous.bin"]
        end
        cancelled[] = false
        mode[] = :valid
        @test_throws "encoded output limit exceeded" C.write_image(path,image;format=:fixture_write,registry,
            limits=C.CodecLimits(encoded_bytes=1))
        @test read(path,String) == "previous"
        @test_throws "short image write" C.encode_image(StalledCodecIO(),image;format=:fixture_write,registry)
        @test C.write_image(path,image;format=:fixture_write,registry).written_bytes == 2
        @test read(path) == UInt8[0xab,0xcd]
        @test readdir(dir) == ["previous.bin"]
    end
end

"""Charge incremental reads and revisited bytes to the same inspection budget."""
function test_codec_inspection_budget()
    C = ImageCodecs
    observed = Ref{Tuple}()
    inspection = function (stream,limits,cancelled)
        start = position(stream)
        signature = read(stream,UInt8)
        trailing = read(stream,2)
        seek(stream,start)
        reread = read!(stream,Vector{UInt8}(undef,2))
        observed[] = (signature,trailing,reread,bytesavailable(stream),eof(stream),isopen(stream))
        return C.ImageHeader(2,1,:seek_fixture,:rgba,8,:straight,:srgb,:declared,1)
    end
    provider = C.CodecProvider(:reader,:seek_fixture,Returns(true),inspection,nothing,nothing;
        probe=prefix -> prefix == UInt8[0x42],probe_bytes=1)
    registry = C.CodecRegistry([provider])
    input = IOBuffer(UInt8[0,0x42,0x10,0x20,0x30])
    seek(input,1)
    header = C.inspect_image(input;registry,limits=C.CodecLimits(header_bytes=5))
    @test (header.format,header.width,header.height) == (:seek_fixture,2,1)
    @test observed[] == (0x42,UInt8[0x10,0x20],UInt8[0x42,0x10],0,false,true)
    @test position(input) == 3 && isopen(input)

    seek(input,1)
    @test_throws "header byte limit exceeded" C.inspect_image(input;registry,limits=C.CodecLimits(header_bytes=4))
    @test position(input) == 1 && isopen(input)
end

"""Bound padded provider input and account for its normalized and opaque copies."""
function test_codec_provider_encoding_budget()
    C,S = ImageCodecs,Vellum.ImageStorage
    descriptor = S.PixelDescriptor(S.ImageMetadata(2,1;format=:bgra8,alpha=:straight);row_stride=12)
    bytes = UInt8[20,40,60,128,30,20,10,255,0xfe,0xfe,0xfe,0xfe]
    source = S.wrap_buffer(bytes,descriptor)
    background = rgb(100,110,120)
    try
        @test_throws "decoded byte limit exceeded" C.encode_image(source;format=:ppm,background,
            limits=C.CodecLimits(decoded_bytes=7))
        @test_throws "explicit background" C.encode_image(source;format=:ppm)
        @test_throws "quality must be 1..100" C.encode_image(source;format=:ppm,background,quality=0)
        encoded = IOBuffer()
        report = C.encode_image(encoded,source;format=:ppm,background,limits=C.CodecLimits(decoded_bytes=8))
        output = take!(encoded)
        @test report.written_bytes == length(output) && report.source_staging_bytes == 16
        decoded = C.decode_image(output)
        try
            @test S.with_pixels(decoded.buffer) do lease
                [S.read_channel(lease,1,x,c) for x in 1:2 for c in 1:4]
            end == UInt8[80,75,70,255,10,20,30,255]
        finally
            close(decoded)
        end
        @test bytes == UInt8[20,40,60,128,30,20,10,255,0xfe,0xfe,0xfe,0xfe]
    finally
        close(source)
    end
end

"""Exercise failure contracts across public codec functions."""
function test_codec_failures()
    @testset "Codec provider failure and publication boundaries" begin
        test_codec_page_failures()
        test_codec_write_failures()
        test_codec_inspection_budget()
        test_codec_provider_encoding_budget()
    end
end
