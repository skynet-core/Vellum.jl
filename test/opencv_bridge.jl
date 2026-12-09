using Test, Vellum

@testset "Custom OpenCV provider and native jobs" begin
    S = Vellum.ImageStorage
    N = Vellum.NativeInterop
    path = only(ARGS)
    provider = N.NativeLibrary(path)
    version = opencv_version()
    @test VersionNumber(version).major == 4
    @test opencv_version(;library=provider) == version
    @test opencv_version(;library=path) == version
    @test Base.get_extension(Vellum,:VellumOpenCVExt) === nothing

    descriptor = S.PixelDescriptor(4,3;format=:bgr8,alpha=:none,row_stride=16)
    original = UInt8[mod(37i,251) for i in 1:52]
    roi = (1,1,2,2)
    expected = copy(original)
    for row in (20:25,36:41)
        expected[row] .= .~original[row]
    end

    for library in (nothing,provider)
        bytes = copy(original)
        buffer = S.wrap_buffer(bytes,descriptor)
        try
            opencv_invert!(buffer;roi,library)
            @test bytes == expected
            gray = opencv_gray(buffer;roi,library)
            try
                close(buffer)
                @test gray.report.copied_bytes == 4
                @test S.image_metadata(gray.buffer).format === :gray8
                S.with_pixels(gray.buffer) do lease
                    @test S.read_channel(lease,1,1,1) ≈
                        round(Int,sum(expected[20:22] .* (0.114,0.587,0.299))) atol=1
                end
            finally
                close(gray.buffer)
            end
        finally
            close(buffer)
        end
    end

    bytes = copy(original)
    buffer = S.wrap_buffer(bytes,descriptor)
    try
        job = N.submit_invert!(provider,buffer,roi)
        try
            @test_throws ArgumentError S.borrow_pixels(buffer)
            @test_throws ArgumentError N.submit_invert!(provider,buffer,roi)
            @test S.storage_revision(buffer) == 0
            @test wait(job) === nothing
            @test S.storage_revision(buffer) == 1
            @test bytes == expected
            S.with_pixels(buffer) do lease
                @test S.read_channel(lease,2,2,1) == expected[20]
            end
            @test wait(job) === nothing
            @test S.storage_revision(buffer) == 1
        finally
            close(job)
        end
    finally
        close(buffer)
    end

    for finish in (close,finalize)
        bytes = copy(original)
        releases = Vector{UInt8}[]
        buffer = GC.@preserve bytes S.wrap_pointer(pointer(bytes),length(bytes),descriptor;
            owner=bytes,release=data->push!(releases,copy(data)))
        try
            job = N.submit_invert!(provider,buffer,roi)
            try
                close(buffer)
                GC.gc()
                @test isempty(releases)
                finish(job)
                @test releases == [expected]
                close(job)
                @test length(releases) == 1
            finally
                close(job)
            end
        finally
            close(buffer)
        end
    end

    for finish in (close,wait)
        bytes = copy(original)
        buffer = S.wrap_buffer(bytes,descriptor)
        try
            job = N.submit_invert!(provider,buffer,roi)
            try
                @test N.cancel!(job) === nothing
                @test_throws ArgumentError S.borrow_pixels(buffer)
                status = try
                    finish(job)
                catch error
                    finish === wait && error isa N.NativeError || rethrow()
                    error
                end
                @test status === nothing || status.operation === :async_invert_bgr8
            finally
                close(job)
            end
            @test N.cancel!(job) === nothing
            @test S.storage_revision(buffer) == 1
            # Cancellation may race with processing. Bytes outside the ROI
            # must be untouched and the write lease must be available again.
            S.with_pixels(identity,buffer;access=:write)
            unchanged = setdiff(eachindex(bytes),[20:25;36:41])
            @test bytes[unchanged] == original[unchanged]
        finally
            close(buffer)
        end
    end
end
