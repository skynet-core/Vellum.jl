module NativeInteropTests

using Test, Vellum, Libdl

const N = Vellum.NativeInterop
const S = Vellum.ImageStorage
const VERSION_STRING = UInt8[codeunits("4.14.0")...,0]

"""
    OTHER_VERSION_STRING

Ordinary NUL-terminated version bytes kept resident for the second test ABI table.
"""
const OTHER_VERSION_STRING = UInt8[codeunits("4.15.0")...,0]

"""The fake adapter owns each output and retains an input descriptor for each job."""
Base.@kwdef mutable struct Adapter
    version::UInt32 = 1
    size::UInt32 = sizeof(N.CPixels)
    fail::Symbol = :none
    next::UInt = 0x10
    images::Dict{Ptr{Cvoid},N.CPixels} = Dict{Ptr{Cvoid},N.CPixels}()
    outputs::Dict{Ptr{Cvoid},Vector{UInt8}} = Dict{Ptr{Cvoid},Vector{UInt8}}()
    jobs::Dict{Ptr{Cvoid},Tuple{N.CPixels,UInt32}} = Dict{Ptr{Cvoid},Tuple{N.CPixels,UInt32}}()
    cancelled::Set{Ptr{Cvoid}} = Set{Ptr{Cvoid}}()
    calls::Vector{Tuple} = Tuple[]
end

const ACTIVE = Ref{Adapter}()

abi_version() = ACTIVE[].version
descriptor_size() = ACTIVE[].size
opencv_version() = ACTIVE[].fail === :version ? Cstring(C_NULL) : Cstring(pointer(VERSION_STRING))

"""
    other_opencv_version()

Return the version supplied by a second table with the same nominal handle.
"""
other_opencv_version() = Cstring(pointer(OTHER_VERSION_STRING))

new_id!(a) = Ptr{Cvoid}(a.next += 1)

"""Return a nonzero status and write a diagnostic bounded by the ABI buffer."""
function failed(error, capacity; full=false)
    bytes = full ? fill(UInt8('x'),Int(capacity)) : UInt8[codeunits("fixture rejects operation")...,0]
    GC.@preserve bytes unsafe_copyto!(error,pointer(bytes),min(length(bytes),Int(capacity)))
    return Int32(17)
end

function borrow(descriptor, owner, retain, release, result, error, capacity)
    a = ACTIVE[]
    d = unsafe_load(descriptor)
    push!(a.calls,(:borrow,d,owner,retain,release))
    a.fail === :borrow && return failed(error,capacity;full=true)
    a.fail === :null_borrow && return Int32(0)
    id = new_id!(a)
    a.images[id] = d
    unsafe_store!(result,id)
    return Int32(0)
end

function release_image(id)
    a = ACTIVE[]
    push!(a.calls,(:release,id))
    delete!(a.images,id)
    delete!(a.outputs,id)
    return nothing
end

function invert_bytes!(d)
    for y in 0:Int(d.height)-1, x in 0:Int(d.width)-1, c in 1:3
        i = y*d.row_stride + x*d.pixel_stride + c
        unsafe_store!(d.data,~unsafe_load(d.data,i),i)
    end
end

function invert(id, mode, error, capacity)
    a = ACTIVE[]
    push!(a.calls,(:invert,mode))
    d = a.images[id]
    d.access == 2 && d.format == 3 || return failed(error,capacity)
    invert_bytes!(d)
    return Int32(0)
end

function convert_image(id,result,error,capacity,grayscale)
    a = ACTIVE[]
    a.fail === :convert && return failed(error,capacity)
    a.fail === :null_output && return Int32(0)
    source = a.images[id]
    channels = grayscale ? 1 : 3
    bytes = UInt8[]
    for y in 0:Int(source.height)-1, x in 0:Int(source.width)-1
        start = y*source.row_stride + x*source.pixel_stride
        for c in channels:-1:1
            push!(bytes,unsafe_load(source.data,start+c))
        end
    end
    id = new_id!(a)
    a.outputs[id] = bytes
    a.images[id] = N.CPixels(sizeof(N.CPixels),1,pointer(bytes),length(bytes),source.width,
        source.height,source.width*channels,channels,grayscale ? 1 : 3,0,1,1)
    unsafe_store!(result,id)
    return Int32(0)
end

rgb_to_bgr(id,result,error,capacity) = convert_image(id,result,error,capacity,false)
gray(id,result,error,capacity) = convert_image(id,result,error,capacity,true)

function describe(id,output,error,capacity)
    a = ACTIVE[]
    a.fail === :describe && return failed(error,capacity)
    d = a.images[id]
    version = a.fail === :output_abi ? 2 : d.abi_version
    length = a.fail === :output_span ? 1 : d.byte_length
    unsafe_store!(output,N.CPixels(d.struct_size,version,d.data,length,d.width,d.height,
        d.row_stride,d.pixel_stride,d.format,d.alpha,d.color_space,d.access))
    return Int32(0)
end

function submit(id,mode,result,error,capacity)
    a = ACTIVE[]
    a.fail === :submit && return failed(error,capacity)
    a.fail === :null_job && return Int32(0)
    job = new_id!(a)
    a.jobs[job] = (a.images[id],mode)
    unsafe_store!(result,job)
    return Int32(0)
end

function wait_for_job(job,error,capacity)
    a = ACTIVE[]
    d,mode = a.jobs[job]
    push!(a.calls,(:wait,job,mode))
    (a.fail === :wait || job in a.cancelled) && return failed(error,capacity)
    invert_bytes!(d)
    return Int32(0)
end

function release_job(job)
    a = ACTIVE[]
    push!(a.calls,(:release_job,job))
    delete!(a.jobs,job)
    delete!(a.cancelled,job)
    return nothing
end

function cancel_job(job)
    push!(ACTIVE[].cancelled,job)
    return nothing
end

const ENTRY = Dict{Symbol,Ptr{Cvoid}}(
    :vtr_abi_version => @cfunction(abi_version,UInt32,()),
    :vtr_descriptor_size => @cfunction(descriptor_size,UInt32,()),
    :vtr_opencv_version => @cfunction(opencv_version,Cstring,()),
    :vtr_borrow => @cfunction(borrow,Int32,(Ptr{N.CPixels},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ptr{Ptr{Cvoid}},Ptr{UInt8},UInt64)),
    :vtr_release => @cfunction(release_image,Cvoid,(Ptr{Cvoid},)),
    :vtr_invert => @cfunction(invert,Int32,(Ptr{Cvoid},UInt32,Ptr{UInt8},UInt64)),
    :vtr_rgb_to_bgr => @cfunction(rgb_to_bgr,Int32,(Ptr{Cvoid},Ptr{Ptr{Cvoid}},Ptr{UInt8},UInt64)),
    :vtr_opencv_gray => @cfunction(gray,Int32,(Ptr{Cvoid},Ptr{Ptr{Cvoid}},Ptr{UInt8},UInt64)),
    :vtr_describe => @cfunction(describe,Int32,(Ptr{Cvoid},Ptr{N.CPixels},Ptr{UInt8},UInt64)),
    :vtr_submit => @cfunction(submit,Int32,(Ptr{Cvoid},UInt32,Ptr{Ptr{Cvoid}},Ptr{UInt8},UInt64)),
    :vtr_wait => @cfunction(wait_for_job,Int32,(Ptr{Cvoid},Ptr{UInt8},UInt64)),
    :vtr_job_release => @cfunction(release_job,Cvoid,(Ptr{Cvoid},)),
    :vtr_cancel => @cfunction(cancel_job,Cvoid,(Ptr{Cvoid},)))

library(entry=ENTRY) = N.NativeLibrary(Ptr{Cvoid}(UInt(1)),entry)

function check_abi()
    a = ACTIVE[] = Adapter()
    @test N.opencv_version(library()) == "4.14.0"
    a.fail = :version
    @test_throws "null OpenCV version" N.opencv_version(library())
    a.version = 2
    @test_throws "incompatible Vellum native ABI" library()
    a.version,a.size = 1,4
    @test_throws "incompatible Vellum native ABI" library()
    @test_throws ErrorException N.NativeLibrary(Libdl.dlpath("libjulia"))
end

function check_scoped()
    a = ACTIVE[] = Adapter()
    lib = library()
    original = UInt8.(1:36)
    bytes = copy(original)
    src = S.wrap_buffer(bytes,S.PixelDescriptor(4,2;format=:bgr8,row_stride=18,pixel_stride=4,offset=1))
    region = (1,0,2,2)
    try
        handle = N.with_native(lib,src,region;access=:write) do h
            _,d,owner,retain,release = last(a.calls)
            @test (d.width,d.height,d.row_stride,d.pixel_stride,d.format,d.access) == (2,2,18,4,3,2)
            @test (owner,retain,release) == (C_NULL,C_NULL,C_NULL)
            @test d.data == pointer(bytes,6) && d.byte_length == length(bytes)-5
            @test N.invert!(h;opencv=false) === nothing
            @test last(a.calls) == (:invert,1)
            return h
        end
        expected = copy(original)
        for i in (6:8,10:12,24:26,28:30)
            expected[i] .= .~expected[i]
        end
        @test bytes == expected && isempty(a.images)
        @test close(handle) === nothing
        @test_throws "native handle is closed" N.invert!(handle)
        @test_throws "native handle is closed" N.rgb_to_bgr(handle)
        @test_throws "callback failed" N.with_native(_ -> error("callback failed"),lib,src)
        @test isempty(a.images)
        a.fail = :borrow
        @test_throws N.NativeError(:borrow,17,repeat("x",512)) N.with_native(identity,lib,src)
        @test sprint(showerror,N.NativeError(:borrow,17,"failed")) == "native borrow failed (17): failed"
        a.fail = :null_borrow
        @test_throws "null borrowed handle" N.with_native(identity,lib,src)
        a.fail = :none
        @test_throws N.NativeError(:invert_bgr8,17,"fixture rejects operation") N.with_native(N.invert!,lib,src)
        @test S.with_pixels(_ -> true,src;access=:write)
    finally
        close(src)
    end
end

function check_outputs()
    a = ACTIVE[] = Adapter()
    lib = library()
    src = S.wrap_buffer(UInt8[1,2,3,4,5,6],S.PixelDescriptor(2,1;format=:rgb8))
    try
        for (convert,format,reason,count) in ((N.rgb_to_bgr,:bgr8,:format,6),(N.opencv_gray,:gray8,:opencv_gray,2))
            result = N.with_native(convert,lib,src)
            try
                @test S.image_metadata(result.buffer).format === format
                @test result.report.copied_bytes == count && result.report.conversions == (reason,)
                @test S.with_pixels(p -> S.read_channel(p,1,2,1),result.buffer) == (format === :bgr8 ? 6 : 4)
                @test length(a.outputs) == 1
            finally
                close(result.buffer)
                close(result.buffer)
            end
            @test isempty(a.images) && isempty(a.outputs)
        end
        for (failure,message) in ((:convert,"fixture rejects operation"),(:null_output,"null output handle"),
                                  (:describe,"fixture rejects operation"),(:output_abi,"incompatible native output"),
                                  (:output_span,"foreign byte length too small"))
            a.fail = failure
            @test_throws message N.with_native(N.rgb_to_bgr,lib,src)
            @test isempty(a.outputs) && isempty(a.images)
        end
    finally
        close(src)
    end
end

function check_jobs()
    a = ACTIVE[] = Adapter()
    lib = library()
    bytes = UInt8[1,2,3,4,5,6]
    src = S.wrap_buffer(bytes,S.PixelDescriptor(2,1;format=:bgr8))
    try
        missing_wait = library(filter(p -> first(p) !== :vtr_wait, ENTRY))
        @test_throws KeyError N.submit_invert!(missing_wait,src)
        @test S.storage_revision(src) == 0 && isempty(a.calls)
        for (failure,message) in ((:submit,"fixture rejects operation"),(:null_job,"null job handle"))
            a.fail = failure
            @test_throws message N.submit_invert!(lib,src)
            @test isempty(a.images) && isempty(a.jobs)
            @test S.with_pixels(_ -> true,src;access=:write)
        end
        a.fail = :none
        job = N.submit_invert!(lib,src,(1,0,1,1);opencv=false)
        id = job.pointer
        @test isempty(a.images) && haskey(N.PENDING,UInt(id))
        @test_throws ArgumentError S.borrow_pixels(src)
        @test wait(job) === nothing && wait(job) === nothing
        @test a.calls[end-1:end] == [(:wait,id,1),(:release_job,id)]
        @test bytes == [1,2,3,251,250,249]
        @test !haskey(N.PENDING,UInt(id)) && isempty(a.jobs)

        cancelled = N.submit_invert!(lib,src)
        @test N.cancel!(cancelled) === nothing
        @test_throws N.NativeError(:async_invert_bgr8,17,"fixture rejects operation") wait(cancelled)
        @test N.cancel!(cancelled) === nothing && close(cancelled) === nothing
        a.fail = :wait
        @test close(N.submit_invert!(lib,src)) === nothing
        @test isempty(a.jobs) && isempty(a.cancelled) && isempty(N.PENDING)
        @test S.with_pixels(_ -> true,src;access=:write)
    finally
        close(src)
    end
end

"""
    check_opencv_facade()

Check explicit OpenCV ABI tables, scoped BGR views and budgeted RGB conversion
through the compatibility facade.
"""
function check_opencv_facade()
    adapter = ACTIVE[] = Adapter()
    primary = library()
    entries = copy(ENTRY)
    entries[:vtr_opencv_version] = @cfunction(other_opencv_version,Cstring,())
    alternate = library(entries)
    incomplete = library(filter(pair -> first(pair) !== :vtr_opencv_gray,ENTRY))
    @test Vellum.opencv_version(;library=primary) == "4.14.0"
    @test Vellum.opencv_version(;library=alternate) == "4.15.0"
    @test_throws KeyError Vellum.opencv_version(;library=incomplete)
    @test Vellum.opencv_version(;library=primary) == "4.14.0"
    @test_throws ArgumentError Vellum.opencv_version(;library=1)

    bytes = UInt8.(1:40)
    source = S.wrap_buffer(bytes,S.PixelDescriptor(4,2;format=:bgr8,row_stride=16))
    roi = (1,0,2,2)
    try
        @test_throws ArgumentError Vellum.with_opencv(identity,source;library=primary,access=:unknown)
        @test_throws ArgumentError Vellum.with_opencv(identity,source;library=primary,roi=(true,0,2,2))
        @test_throws ArgumentError Vellum.with_opencv(identity,source;library=primary,roi=(3,0,2,2))
        @test_throws "consumer callback failed" Vellum.with_opencv(source;library=primary,roi,access=:write) do view
            @test Vellum.opencv_invert!(view) === nothing
            error("consumer callback failed")
        end
        @test isempty(adapter.images) && S.storage_revision(source)==1
        expected = UInt8.(1:40)
        expected[[4:9;20:25]] .= .~expected[[4:9;20:25]]
        @test bytes == expected
        expired = Vellum.with_opencv(source;library=primary,roi) do view
            @test_throws "OpenCV view is read-only" Vellum.opencv_invert!(view)
            return view
        end
        @test_throws "outside its owning task or scope" Vellum.opencv_gray(expired)
        gray = Vellum.opencv_gray(source;library=alternate,roi,budget_bytes=4)
        try
            close(source)
            @test gray.report.copied_bytes == 4 && gray.report.conversions == (:opencv_gray,)
            @test S.with_pixels(lease -> S.read_channel(lease,2,1,1),gray.buffer) == expected[20]
        finally
            close(gray.buffer)
        end
        @test isempty(adapter.images) && isempty(adapter.outputs)
    finally
        close(source)
    end

    rgb = S.wrap_buffer(UInt8[1,2,3,4,5,6,90,91,7,8,9,10,11,12,92,93],
                        S.PixelDescriptor(2,2;format=:rgb8,row_stride=8))
    try
        empty!(adapter.calls)
        @test_throws S.UnsupportedStorageError Vellum.opencv_gray(rgb;library=primary)
        @test_throws "gray allocation exceeds byte budget" Vellum.opencv_gray(rgb;library=primary,budget_bytes=3)
        @test_throws "conversion exceeds byte budget" Vellum.opencv_gray(rgb;
            library=primary,copy_policy=:allow,budget_bytes=15)
        @test isempty(adapter.calls)
        result = Vellum.opencv_gray(rgb;library=primary,copy_policy=:allow,budget_bytes=16)
        try
            @test result.report.copied_bytes == 16
            @test result.report.conversions == (:format,:layout,:opencv_gray)
            actual = S.with_pixels(result.buffer) do lease
                [S.read_channel(lease,y,x,1) for y in 1:2, x in 1:2]
            end
            @test actual == [3 6; 9 12]
        finally
            close(result.buffer)
        end
        @test isempty(adapter.images) && isempty(adapter.outputs)
    finally
        close(rgb)
    end
end

function run()
    @testset "Native interop ABI admission" check_abi()
    @testset "Borrowed native handles and pixels" check_scoped()
    @testset "Owned native output and rollback" check_outputs()
    @testset "Native jobs, cancellation and lease retirement" check_jobs()
    @testset "OpenCV compatibility facade" check_opencv_facade()
end

end
