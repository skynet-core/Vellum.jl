"""
    LegacySharedMemory

Store the legacy bridge's accepted frame, damage arguments and scripted statuses.
"""
Base.@kwdef mutable struct LegacySharedMemory
    status::Dict{Symbol,Cint} = Dict{Symbol,Cint}()
    opens::Vector{Tuple} = Tuple[]
    offers::Vector{Tuple} = Tuple[]
    pixels::Vector{UInt8} = UInt8[]
    size::NTuple{2,Int} = (0,0)
    commits::Int = 0
    revision::UInt64 = 0
    detached::Bool = false
end

const LEGACY_ACTIVE = Ref{LegacySharedMemory}()

legacy_fixture(handle) = unsafe_pointer_to_objref(handle)::LegacySharedMemory

function legacy_open(display,shm,surface,w,h)
    fixture = LEGACY_ACTIVE[]
    push!(fixture.opens,(display,shm,surface,w,h))
    return get(fixture.status,:open,0) == 0 ? pointer_from_objref(fixture) : C_NULL
end

function legacy_present(handle,pixels,n,w,h,revision,damage)
    fixture = legacy_fixture(handle)
    push!(fixture.offers,(n,w,h,revision,unsafe_load(damage)))
    status = get(fixture.status,:present,Cint(0))
    if status == 0
        fixture.pixels = copy(unsafe_wrap(Vector{UInt8},pixels,Int(n)))
        fixture.size = (w,h)
        fixture.commits += 1
        fixture.revision = revision
    end
    return status
end

function legacy_detach(handle)
    fixture = legacy_fixture(handle)
    status = get(fixture.status,:detach,Cint(0))
    status == 0 && (fixture.detached = true)
    return status
end

function legacy_stats(handle,output,count)
    fixture = legacy_fixture(handle)
    values = (;fixture.revision,fixture.commits,width=fixture.size[1],height=fixture.size[2],fixture.detached)
    for i in 1:Int(count)
        unsafe_store!(output,UInt64(get(values,W.STATS[i],0)),i)
    end
    return get(fixture.status,:stats,Cint(0))
end

function legacy_capture(handle,dest,count)
    fixture = legacy_fixture(handle)
    pixels = fixture.pixels
    GC.@preserve pixels unsafe_copyto!(dest,pointer(pixels),Int(count))
    return get(fixture.status,:capture,Cint(0))
end

legacy_close(handle) = get(legacy_fixture(handle).status,:close,Cint(0))

"""C-compatible addresses for each of the six required legacy SHM operations."""
const LEGACY_ENTRY = (;
    vetra_wl_open=@cfunction(legacy_open,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Cint,Cint)),
    vetra_wl_present=@cfunction(legacy_present,Cint,
        (Ptr{Cvoid},Ptr{UInt8},Csize_t,Cint,Cint,UInt64,Ptr{NTuple{4,Cint}})),
    vetra_wl_detach=@cfunction(legacy_detach,Cint,(Ptr{Cvoid},)),
    vetra_wl_stats=@cfunction(legacy_stats,Cint,(Ptr{Cvoid},Ptr{UInt64},Csize_t)),
    vetra_wl_capture=@cfunction(legacy_capture,Cint,(Ptr{Cvoid},Ptr{UInt8},Csize_t)),
    vetra_wl_close=@cfunction(legacy_close,Cint,(Ptr{Cvoid},)))

"""
    check_legacy_bridge()

Verify the typed bridge arguments, output counters, error translations and
retryable teardown without loading a Wayland compositor.
"""
function check_legacy_bridge()
    fixture = LEGACY_ACTIVE[] = LegacySharedMemory()
    library = Libdl.dlpath("libjulia")
    lookup(handle,name) = (@test handle != C_NULL; getproperty(LEGACY_ENTRY,name))
    @test_throws ArgumentError W.Presenter("relative.so",DISPLAY,SHM,SURFACE;max_size=(6,5))
    @test_throws ArgumentError W.Presenter(library,C_NULL,SHM,SURFACE;max_size=(6,5))
    @test_throws ArgumentError W.Presenter(library,DISPLAY,SHM,SURFACE;max_size=(0,5))
    @test_throws "vetra_wl_open" W.Presenter(library,DISPLAY,SHM,SURFACE;max_size=(6,5))
    fixture.status[:open] = 1
    @test_throws "rejected the surface" W.BridgePresenter(library,DISPLAY,SHM,SURFACE;max_size=(6,5),lookup)
    delete!(fixture.status,:open)
    presenter = W.BridgePresenter(library,DISPLAY,SHM,SURFACE;max_size=(6,5),lookup)
    source,large = source_surface(4,3),source_surface(7,2)
    try
        @test last(fixture.opens) == (DISPLAY,SHM,SURFACE,6,5)
        @test_throws "no Wayland SHM buffer" W.capture(presenter)
        @test_throws ArgumentError present!(presenter,source,-1)
        @test_throws ArgumentError present!(presenter,source,1;damage=(0,0,5,1))
        @test_throws "exceeds the mapped extent" present!(presenter,large,1)
        large.valid[] = false
        @test_throws "source surface is invalid" present!(presenter,large,1)
        @test isempty(fixture.offers)
        @test present!(presenter,source,1) === :accepted
        @test last(fixture.offers) == (48,4,3,1,(0,0,4,3))
        source.image[2,2] = rgbx(16,17,18,24)
        for (status,expected) in ((1,:busy),(2,:unchanged))
            fixture.status[:present] = status
            @test present!(presenter,source,2;damage=(1,1,2,1)) === expected
            @test last(fixture.offers) == (48,4,3,2,(1,1,3,2))
            @test W.statistics(presenter).revision == 1
        end
        fixture.status[:present] = 3
        @test_throws ArgumentError present!(presenter,source,2)
        fixture.status[:present] = 4
        @test_throws "staging failed with status 4" present!(presenter,source,2)
        delete!(fixture.status,:present)
        @test present!(presenter,source,2;damage=(1,1,1,1)) === :accepted
        @test W.capture(presenter).data == source.image.data
        @test W.statistics(presenter).commits == 2
        for (operation,f) in ((:capture,W.capture),(:stats,W.statistics),(:detach,W.detach!))
            fixture.status[operation] = 4
            @test_throws "failed with status 4" f(presenter)
            delete!(fixture.status,operation)
        end
        @test W.detach!(presenter) === nothing && W.statistics(presenter).detached == 1

        owner = presenter.owner
        presenter.owner = -1
        try
            @test_throws "wrong Wayland SHM owner thread" W.statistics(presenter)
            @test_throws "wrong Wayland SHM owner thread" close(presenter)
        finally
            presenter.owner = owner
        end
        fixture.status[:close] = 1
        @test_throws "detach and dispatch" close(presenter)
        fixture.status[:close] = 4
        @test_throws "close failed with status 4" close(presenter)
        @test presenter.handle != C_NULL && W.statistics(presenter).revision == 2
    finally
        empty!(fixture.status)
        close(presenter)
        close(source)
        close(large)
    end
    @test close(presenter) === nothing
    @test_throws "presenter is closed" W.statistics(presenter)
end
