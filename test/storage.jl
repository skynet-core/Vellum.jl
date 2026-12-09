"""
    test_storage()

Verify scoped pixels, layout conversion and brush storage through their public APIs.
"""
function test_storage()
    @testset "Pixel leases and converted buffers" begin
        S = Vellum.ImageStorage
        buffer = S.allocate_buffer(4,2;row_stride=20)
        try
            S.with_pixels(buffer;access=:write) do lease
                S.write_channel!(lease,255,2,3,1)
                S.write_channel!(lease,255,2,3,4)
            end
            view = S.buffer_view(buffer,(2,1,1,1);readonly=true)
            @test S.with_pixels(l->S.read_channel(l,1,1,1),view) == 255
            @test_throws ArgumentError S.borrow_pixels(view;access=:write)
            @test_throws ArgumentError S.buffer_view(buffer,(4,0,1,1))
            packed = S.convert_buffer(buffer;format=:bgra8)
            try
                @test S.with_pixels(l->S.read_channel(l,2,3,3),packed.buffer) == 255
            finally
                close(packed.buffer)
            end
        finally
            close(buffer)
        end
        @test_throws ArgumentError S.borrow_pixels(buffer)
    end

    @testset "Pixel buffer revisions and strided conversions" check_pixel_storage_contract()

    @testset "Brush preview, history and tiles" begin
        B = Brushes
        layer = B.PaintLayer(16,16;tile_size=4)
        brush = B.RoundBrush(diameter=3,color=(255,0,0))
        id = B.begin_stroke!(layer,brush,B.PointerSample(4,4,0,1))
        B.append_samples!(layer,id,[B.PointerSample(10,4,1,1)])
        @test B.paint_usage(layer).active_tiles > 0
        @test B.commit_stroke!(layer,id).tiles > 0
        rev = B.paint_revision(layer)
        try
            @test Vellum.ImageStorage.with_pixels(l->Vellum.ImageStorage.read_channel(l,1,1,1),rev,(4,4,1,1);copy_policy=:allow) > 0
        finally
            close(rev)
        end
        @test B.undo!(layer) == id
        @test B.paint_usage(layer).committed_tiles == 0
        @test B.redo!(layer) == id
    end
end

"""
    check_pixel_storage_contract()

Check exact packed bytes and the damage published by each accepted mutation.
"""
function check_pixel_storage_contract()
    S = Vellum.ImageStorage
    layout = S.PixelDescriptor(2,2;format=:gray8,pixel_stride=2,row_stride=7,offset=1)
    bytes = fill(0x5a,12)
    bytes[[2,4,9,11]] = [0x00,0x40,0x80,0xff]
    buffer = S.wrap_buffer(bytes,layout)
    try
        @test S.descriptor_extent(layout) == 11
        @test_throws ArgumentError S.wrap_buffer(view(bytes,2:9),S.PixelDescriptor(2,1;format=:gray8))
        @test_throws S.UnsupportedStorageError S.borrow_pixels(buffer;layout=:packed)
        exhausted = S.UnsupportedStorageError("converted write leases have no implicit copy-back")
        @test_throws exhausted S.borrow_pixels(buffer;layout=:packed,copy_policy=:allow,access=:write)
        @test sprint(showerror,exhausted) == "converted write leases have no implicit copy-back"
        @test_throws ArgumentError S.borrow_pixels(buffer;layout=:packed,copy_policy=:allow,budget_bytes=3)
        packed_lease = S.with_pixels(buffer;layout=:packed,copy_policy=:allow,budget_bytes=4) do lease
            @test lease.report.copied_bytes == 4
            @test lease.report.conversions == (:layout,)
            @test [S.read_channel(lease,y,x,1) for y in 1:2 for x in 1:2] == [0x00,0x40,0x80,0xff]
            @test_throws BoundsError S.read_channel(lease,1,1,2)
            @test_throws ArgumentError S.write_channel!(lease,0,1,1,1)
            lease
        end
        @test_throws ArgumentError S.read_channel(packed_lease,1,1,1)
        @test_throws ArgumentError S.lease_pointer(packed_lease)
        @test S.storage_revision(buffer) == 0
        @test bytes[setdiff(1:length(bytes),[2,4,9,11])] == fill(0x5a,8)

        linear = S.convert_buffer(buffer;format=:rgb8,color_space=:linear_srgb,budget_bytes=12)
        try
            @test linear.report.conversions == (:format,:color_space,:layout)
            S.with_pixels(linear.buffer) do lease
                @test [S.read_channel(lease,y,x,k) for y in 1:2 for x in 1:2 for k in 1:3] ==
                      repeat([0x00,0x0d,0x37,0xff];inner=3)
            end
            srgb = S.convert_buffer(linear.buffer;format=:gray8,color_space=:srgb,budget_bytes=4)
            try
                @test S.with_pixels(l->[S.read_channel(l,y,x,1) for y in 1:2 for x in 1:2],srgb.buffer) ==
                      [0x00,0x40,0x80,0xff]
            finally
                close(srgb.buffer)
            end
        finally
            close(linear.buffer)
        end

        @test S.damage_since(buffer,0) == (0,0)
        @test_throws ArgumentError S.damage_since(buffer,1)
        @test_throws ArgumentError S.mark_modified!(S.buffer_view(buffer,(0,0,1,1);readonly=true))
        S.with_pixels(buffer,(0,0,1,1)) do lease
            @test_throws ArgumentError S.mark_modified!(buffer,(0,0,1,1))
            @test S.storage_revision(buffer) == 0
            @test S.mark_modified!(buffer,(1,1,1,1)) == 1
            @test S.damage_since(buffer,0) == (11,11)
            @test S.read_channel(lease,1,1,1) == 0
        end
        S.with_pixels(buffer,(0,1,1,1);access=:write) do lease
            S.write_channel!(lease,0x13,1,1,1)
            @test S.storage_revision(buffer) == 1
        end
        @test bytes[9] == 0x13
        @test S.storage_revision(buffer) == 2
        @test S.damage_since(buffer,2) == (0,0)
        @test S.damage_since(buffer,1) == (9,9)
        @test S.damage_since(buffer,0) == (1,12)
    finally
        close(buffer)
    end
    @test_throws ArgumentError S.mark_modified!(buffer)

    @testset "Concurrent revision assignment" begin
        shared = S.allocate_buffer(1,1)
        revisions = Vector{UInt64}(undef,4_096)
        try
            Threads.@threads for index in eachindex(revisions)
                revisions[index] = S.mark_modified!(shared)
            end
            @test sort!(revisions) == 1:length(revisions)
            @test S.storage_revision(shared) == length(revisions)
        finally
            close(shared)
        end
    end
end

"""
    test_opencv()

Check the packaged bridge with padded rows, native scope lifetimes and color conversion.
"""
function test_opencv()
    @testset "Packaged OpenCV and scoped matrix lifetimes" begin
        S = Vellum.ImageStorage
        bytes = fill(UInt8(91),16*3)
        descriptor = S.PixelDescriptor(4,3;format=:bgr8,alpha=:none,row_stride=16)
        buffer = S.wrap_buffer(bytes,descriptor)
        try
            # Start with red pixels and independent sentinel bytes in row padding.
            S.with_pixels(buffer;access=:write) do lease
                for y in 1:3, x in 1:4
                    S.write_channel!(lease,0,y,x,1)
                    S.write_channel!(lease,0,y,x,2)
                    S.write_channel!(lease,255,y,x,3)
                end
            end
            # The first default operation also exercises loading the optional extension.
            opencv_invert!(buffer;roi=(1,1,2,1))
            provider = opencv_provider()
            @test VersionNumber(opencv_version()).major == 4
            @test opencv_version(;library=provider) == opencv_version()
            if Sys.islinux()
                extension = Base.get_extension(Vellum,:VellumOpenCVExt)
                @test extension !== nothing
                @test which(Vellum._with_packaged_opencv,
                    Tuple{Function,S.PixelBuffer,Symbol,typeof(provider)}).module === extension
                native = Vellum._system_opencv(Vellum.Libdl.dlpath(provider.core),Vellum.Libdl.dlpath(provider.imgproc))
                try
                    @test VersionNumber(native.version).major == 4
                finally
                    Vellum.Libdl.dlclose(native.imgproc)
                    Vellum.Libdl.dlclose(native.core)
                end
            end
            gray = opencv_gray(buffer)
            explicit = nothing
            try
                explicit = opencv_gray(buffer;library=provider)
                S.with_pixels(gray.buffer) do lease
                    @test S.read_channel(lease,1,1,1) == 76
                    @test S.read_channel(lease,2,2,1) == 179
                    @test S.read_channel(lease,2,3,1) == 179
                    @test S.read_channel(lease,2,4,1) == 76
                    @test S.read_channel(lease,3,2,1) == 76
                    S.with_pixels(explicit.buffer) do other
                        @test all(S.read_channel(lease,y,x,1) == S.read_channel(other,y,x,1) for y in 1:3, x in 1:4)
                    end
                end
                @test gray.report.copied_bytes == 12
                @test explicit.report.copied_bytes == gray.report.copied_bytes
            finally
                explicit === nothing || close(explicit.buffer)
                close(gray.buffer)
            end
            expired = with_opencv(identity,buffer)
            @test_throws ArgumentError opencv_gray(expired)
            @test_throws ArgumentError with_opencv(opencv_invert!,buffer)
            with_opencv(buffer;library=provider) do view
                wrong_task = @async try
                    opencv_gray(view)
                catch failure
                    failure
                end
                @test fetch(wrong_task) isa ArgumentError
            end
            @test_throws "consumer callback failed" with_opencv(buffer;access=:write,library=provider) do view
                error("consumer callback failed")
            end
            opencv_invert!(buffer;roi=(1,1,2,1),library=provider)
            S.with_pixels(buffer) do lease
                @test S.read_channel(lease,2,3,3) == 255
                @test S.read_channel(lease,2,3,2) == 0
            end
            @test all(==(UInt8(91)),bytes[[13:16;29:32;45:48]])
        finally
            close(buffer)
        end
        rgbimage = new_image(2,2)
        fill!(rgbimage,rgba(255,0,0,255))
        converted = opencv_gray(rgbimage;copy_policy=:allow,matte=(0,0,0))
        try
            @test S.with_pixels(l->S.read_channel(l,1,1,1),converted.buffer) == 76
        finally
            close(converted.buffer)
        end
        @test_throws ArgumentError opencv_version(library="unavailable-test-provider")
    end
end
