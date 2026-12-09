"""
    WaylandUnitTests

Drive both Wayland SHM presenters through their C entry points without a compositor.
"""
module WaylandUnitTests

using Test, Vellum, Libdl

const W = Vellum.WaylandSHM
const DISPLAY = Ptr{Cvoid}(UInt(0x10))
const SHM = Ptr{Cvoid}(UInt(0x20))
const SURFACE = Ptr{Cvoid}(UInt(0x30))
const POOL = Ptr{Cvoid}(UInt(0x40))
const POOL_INTERFACE = Ptr{Cvoid}(UInt(0x50))
const BUFFER_INTERFACE = Ptr{Cvoid}(UInt(0x60))

"""
    SharedMemoryClient

Record Wayland requests, keep a second read-only mapping of the shared file,
and retain the registered C listener pointers for explicit release events.
"""
Base.@kwdef mutable struct SharedMemoryClient
    version::UInt32 = 4
    failed::Cint = 0
    reject::Symbol = :none
    requests::Vector{Tuple} = Tuple[]
    buffers::Dict{Ptr{Cvoid},NTuple{3,Int}} = Dict{Ptr{Cvoid},NTuple{3,Int}}()
    listeners::Dict{Ptr{Cvoid},Tuple{Ptr{Cvoid},Ptr{Cvoid}}} = Dict{Ptr{Cvoid},Tuple{Ptr{Cvoid},Ptr{Cvoid}}}()
    next_buffer::UInt = 0x100
    mapped::Ptr{UInt32} = C_NULL
    bytes::Int = 0
    attached::Ptr{Cvoid} = C_NULL
end

const ACTIVE = Ref{SharedMemoryClient}()

proxy_version(proxy) = proxy == SURFACE ? ACTIVE[].version : UInt32(1)
display_error(_) = ACTIVE[].failed

"""Decode the signed C value at the start of a pointer-sized Wayland argument."""
function integer_argument(word)
    shift = ENDIAN_BOM == 0x04030201 ? 0 : Sys.WORD_SIZE-32
    return Int(reinterpret(Cint,(word>>shift)%UInt32))
end

"""Handle just the requests used by the presenter and record each native argument array."""
function request(proxy,opcode,interface,version,flags,words)
    fixture = ACTIVE[]
    count = interface == POOL_INTERFACE ? 3 : interface == BUFFER_INTERFACE ? 6 :
        proxy == SURFACE && opcode == 1 ? 3 : proxy == SURFACE && opcode in (2,9) ? 4 : 0
    args = ntuple(i -> unsafe_load(words,i),count)
    push!(fixture.requests,(proxy,opcode,interface,version,flags,args))
    if interface == POOL_INTERFACE
        fixture.reject === :pool && return C_NULL
        fd,n = integer_argument(args[2]),integer_argument(args[3])
        view = ccall(:mmap,Ptr{UInt32},(Ptr{Cvoid},Csize_t,Cint,Cint,Cint,Int64),C_NULL,n,1,1,fd,0)
        UInt(view) == typemax(UInt) && return C_NULL
        fixture.mapped,fixture.bytes = view,n
        return POOL
    elseif interface == BUFFER_INTERFACE
        fixture.reject === :buffer && return C_NULL
        buffer = Ptr{Cvoid}(fixture.next_buffer += 1)
        fixture.buffers[buffer] = map(integer_argument,args[2:4])
        return buffer
    elseif proxy == SURFACE && opcode == 1
        fixture.attached = Ptr{Cvoid}(first(args))
    elseif proxy == POOL && opcode == 1 && flags == 1
        ccall(:munmap,Cint,(Ptr{Cvoid},Csize_t),fixture.mapped,fixture.bytes)
        fixture.mapped,fixture.bytes = C_NULL,0
    elseif opcode == 0 && flags == 1
        delete!(fixture.buffers,proxy)
        delete!(fixture.listeners,proxy)
    end
    return C_NULL
end

function add_listener(buffer,callback,user)
    fixture = ACTIVE[]
    fixture.reject === :listener && return Cint(-1)
    fixture.listeners[buffer] = (unsafe_load(callback),user)
    return Cint(0)
end

const CLIENT = W.ClientSymbols((
    @cfunction(proxy_version,UInt32,(Ptr{Cvoid},)),
    @cfunction(display_error,Cint,(Ptr{Cvoid},)),
    @cfunction(request,Ptr{Cvoid},(Ptr{Cvoid},UInt32,Ptr{Cvoid},UInt32,UInt32,Ptr{UInt})),
    @cfunction(add_listener,Cint,(Ptr{Cvoid},Ptr{Ptr{Cvoid}},Ptr{Cvoid})),
    POOL_INTERFACE,BUFFER_INTERFACE))

open_presenter(extent) = W.open_shm_presenter(DISPLAY,SHM,SURFACE,extent,Returns(CLIENT))

"""Dispatch the registered C release callback for the selected buffer proxy."""
function release_buffer(fixture,buffer;proxy=buffer)
    callback,user = fixture.listeners[buffer]
    ccall(callback,Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),user,proxy)
end

"""Copy the pixels from the fixture's separate mapping of the attached buffer."""
function attached_words(fixture)
    offset,w,h = fixture.buffers[fixture.attached]
    return copy(unsafe_wrap(Vector{UInt32},fixture.mapped+offset,w*h))
end

"""Return the attached image's native byte order for ARGB8888."""
function expected_words(image)
    bytes = UInt8[]
    for pixel in image
        if ENDIAN_BOM == 0x04030201
            append!(bytes,(pixel.b,pixel.g,pixel.r,pixel.a))
        else
            append!(bytes,(pixel.a,pixel.r,pixel.g,pixel.b))
        end
    end
    return reinterpret(UInt32,bytes)
end

"""Make an idle CPU surface with known opaque and premultiplied rows."""
function source_surface(w,h)
    image = Image(w,h)
    for y in 1:h, x in 1:w
        image[y,x] = rgbx(10x,21y,3x,128+y)
    end
    return CPUBackend.CPUSurface(image)
end

"""
    check_shared_memory()

Check the shared pixels and wire arguments through failed allocation, two
outstanding buffers, single-pixel damage, resize, and close after detachment.
"""
function check_shared_memory()
    fixture = ACTIVE[] = SharedMemoryClient()
    @test_throws ArgumentError W.Presenter(C_NULL,SHM,SURFACE;max_size=(6,5))
    @test_throws ArgumentError W.Presenter(DISPLAY,SHM,SURFACE;max_size=(6,0))
    fixture.failed = 32
    @test_throws "display connection has failed" open_presenter((6,5))
    fixture.failed = 0
    fixture.reject = :pool
    @test_throws "pool allocation failed" open_presenter((6,5))
    @test fixture.mapped == C_NULL
    fixture.reject = :none
    presenter = open_presenter((6,5))
    source = source_surface(4,3)
    resized = source_surface(3,2)
    try
        @test fixture.mapped != pointer(presenter.data) && fixture.bytes == 240
        @test_throws ArgumentError open_presenter((6,5))
        @test_throws ArgumentError W.capture(presenter)
        @test W.statistics(presenter).commits == 0
        @test_throws ArgumentError present!(presenter,source,-1)
        @test_throws ArgumentError present!(presenter,source,1;damage=(3,0,2,1))
        too_wide = source_surface(7,2)
        @test_throws "exceeds the mapped extent" present!(presenter,too_wide,1)
        too_wide.valid[] = false
        @test_throws "source surface is invalid" present!(presenter,too_wide,1)
        close(too_wide)
        for (stage,message) in ((:buffer,"buffer allocation failed"),(:listener,"listener registration failed"))
            fixture.reject = stage
            @test_throws message present!(presenter,source,1)
            @test W.statistics(presenter).commits == 0 && isempty(fixture.buffers)
        end
        fixture.reject = :none
        @test present!(presenter,source,1) === :accepted
        front = fixture.attached
        @test fixture.buffers[front] == (0,4,3)
        @test attached_words(fixture) == expected_words(source.image)
        @test W.capture(presenter).data == source.image.data
        @test present!(presenter,source,1) === :unchanged
        @test_throws "stale Wayland revision" present!(presenter,source,0)

        source.image[2,2] = rgbx(5,7,9,28)
        @test present!(presenter,source,2;damage=(1,1,1,1)) === :accepted
        back = fixture.attached
        @test back != front && fixture.buffers[back] == (120,4,3)
        @test attached_words(fixture) == expected_words(source.image)
        damage = fixture.requests[end-1]
        @test damage[2] == 9 && map(integer_argument,last(damage)) == (1,1,1,1)
        @test present!(presenter,source,3) === :busy
        @test W.statistics(presenter).copied_pixels == 24
        release_buffer(fixture,back;proxy=front)
        @test W.statistics(presenter).in_flight == 2
        release_buffer(fixture,back)
        release_buffer(fixture,back)
        @test W.statistics(presenter).releases == 1
        source.image[3,4] = rgbx(25,30,15,64)
        @test present!(presenter,source,3;damage=(3,2,1,1)) === :accepted
        @test fixture.attached == back && attached_words(fixture) == expected_words(source.image)
        @test W.statistics(presenter).copied_pixels == 25

        release_buffer(fixture,back)
        @test present!(presenter,source,5;damage=(0,0,1,1)) === :accepted
        @test W.statistics(presenter).copied_pixels == 37
        @test map(integer_argument,last(fixture.requests[end-1])) == (0,0,4,3)
        release_buffer(fixture,back)
        fixture.reject = :listener
        @test_throws "listener registration failed" present!(presenter,resized,6)
        @test W.statistics(presenter).revision == 5 && W.capture(presenter).data == source.image.data
        @test haskey(fixture.buffers,back)
        fixture.reject = :none
        @test present!(presenter,resized,6) === :accepted
        @test !haskey(fixture.buffers,back) && attached_words(fixture) == expected_words(resized.image)
        release_buffer(fixture,front)

        owner = presenter.owner
        presenter.owner = -1
        try
            @test_throws "wrong Wayland SHM owner thread" W.capture(presenter)
            @test_throws "wrong Wayland SHM owner thread" close(presenter)
        finally
            presenter.owner = owner
        end
        @test_throws "detach the Wayland SHM presenter" close(presenter)
        W.detach!(presenter)
        request_count = length(fixture.requests)
        @test W.detach!(presenter) === nothing && length(fixture.requests) == request_count
        @test fixture.attached == C_NULL
        @test_throws "presenter is detached" present!(presenter,source,7)
        @test W.statistics(presenter).in_flight == 1
        @test close(presenter) === nothing && close(presenter) === nothing
        @test_throws "presenter is closed" W.statistics(presenter)
        @test isempty(fixture.buffers) && fixture.mapped == C_NULL
    finally
        fixture.failed = 32
        close(presenter)
        close(source)
        close(resized)
    end
end

"""Check full-surface damage on Wayland v3 and teardown after a lost connection."""
function check_lost_connection()
    fixture = ACTIVE[] = SharedMemoryClient(version=3)
    presenter = open_presenter((4,3))
    source = source_surface(4,3)
    try
        @test present!(presenter,source,1;damage=(1,1,1,1)) === :accepted
        damage = fixture.requests[end-1]
        @test damage[2] == 2 && damage[4] == 3
        @test map(integer_argument,last(damage)) == (0,0,typemax(Cint),typemax(Cint))
        fixture.failed = 32
        @test W.statistics(presenter).connection_failed == 1 && W.statistics(presenter).protocol_buffer_damage == 0
        @test_throws "display connection has failed" present!(presenter,source,2)
        @test close(presenter) === nothing
        @test fixture.mapped == C_NULL && isempty(fixture.listeners)
    finally
        fixture.failed = 32
        close(presenter)
        close(source)
    end
end

include("wayland_bridge_unit.jl")

"""Run the headless shared-memory allocation, staging and lifecycle checks."""
function run()
    @testset "Wayland mapped buffers and v4 damage" check_shared_memory()
    @testset "Wayland v3 damage and connection loss" check_lost_connection()
    @testset "Legacy Wayland SHM bridge ABI and recovery" check_legacy_bridge()
end

end
