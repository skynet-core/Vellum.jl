using Test

# The browser wire represents linear-memory addresses as 32-bit offsets. Use
# low-address anonymous memory to exercise the same adapter directly on Linux.
module WindowManagerTestHarness
    module BrowserWire
    export workspace
    const base = Ref{UInt32}(0)
    workspace() = reinterpret(Int32,base[])
    end
    include(joinpath(@__DIR__,"..","src","portable_window_manager.jl"))
    end
if Sys.islinux() && Sys.ARCH === :x86_64
    const H = WindowManagerTestHarness
    const W = H.PortableWindowManager
    bytes = W.WINDOW_ARENA_OFFSET + W.WINDOW_ARENA_BYTES + 4096
    region = ccall(:mmap,Ptr{Cvoid},(Ptr{Cvoid},Csize_t,Cint,Cint,Cint,Int64),C_NULL,bytes,3,0x62,-1,0)
    @test region != Ptr{Cvoid}(-1)
    try
        H.BrowserWire.base[] = UInt32(UInt(region))
        p = W.wmstate()
        W.pw_store!(p,4,2)
        W.pw_store!(p,W.pw_base(Int32(1))+2,42.0)
        @test W.wmNumGet(Int32(1),Int32(2)) == 42
        @test isnan(W.wmNumGet(Int32(0),Int32(2)))
        @test isnan(W.wmNumGet(Int32(129),Int32(2)))
        @test isnan(W.wmNumGet(typemax(Int32),Int32(2)))
        @test isnan(W.wmNumGet(Int32(1),Int32(7)))
        for (id,slot,value) in ((Int32(0),Int32(2),99.0),(Int32(129),Int32(2),99.0),
                                (typemax(Int32),Int32(2),99.0),(Int32(1),Int32(7),99.0),
                                (Int32(1),Int32(2),NaN),(Int32(1),Int32(2),Inf))
            W.wmNumSet(id,slot,value)
        end
        @test W.wmNumGet(Int32(1),Int32(2)) == 42
        W.wmNumSet(Int32(1),Int32(2),21.0)
        @test W.wmNumGet(Int32(1),Int32(2)) == 21
    finally
        ccall(:munmap,Cint,(Ptr{Cvoid},Csize_t),region,bytes)
    end
end

@testset "native window records grow beyond inline capacity" begin
    using VellumUI
    specs=[floating_window(Symbol("window_",i),"Window",(0,0,120,100)) for i in 1:200]
    state=VellumUI.portable_window_state(specs;size=(800,600))
    @test length(state.keys)==200
    @test VellumUI.portable_window_snapshot(state,"window_200").id==200
    @test VellumUI.portable_window_hit(state,20,20)==200
    @test VellumUI.portable_window_pointer!(state,1,7,60,14,1)==1
    @test VellumUI.portable_window_pointer!(state,3,7,70,24,0)==1
    @test VellumUI.portable_window_snapshot(state,"window_200").x==10
end
