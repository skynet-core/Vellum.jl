# Direct slot tests use a low-address arena, matching the browser's Wasm memory.
using Test
module BrowserWire
export workspace, release, foreign
const arena=Ref(Int32(0));const released=Int32[];const freed=Int32[]
workspace()=arena[]
release(h::Int32)=(push!(released,h);nothing)
foreign(::Val{:wire_free},::Type{Nothing},h::Int32)=(push!(freed,h);nothing)
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_properties.jl"))
const P=PortableProperties
@testset "Stable retained property slots" begin
    if Sys.islinux() && Sys.ARCH===:x86_64
        size=16_000_000
        mem=ccall(:mmap,Ptr{UInt8},(Ptr{Cvoid},Csize_t,Cint,Cint,Cint,Clong),C_NULL,size,3,0x22|0x40,-1,0)
        mem==Ptr{UInt8}(-1) && error("mmap failed")
        try
            BrowserWire.arena[]=reinterpret(Int32,UInt32(UInt(mem)))
            unsafe_store!(Ptr{Int32}(P.base()),P.FIXED_SLOTS)
            @test P.readProperty(P.root_nav_id(Int32(1)))==2
            @test P.root_nav_id(Int32(10))==50
            @test P.gallery_id(Int32(0),Int32(3))==5
            @test P.gallery_id(Int32(1),Int32(3))==24
            @test P.gallery_id(Int32(0),Int32(12))==14
            @test P.gallery_id(Int32(1),Int32(12))==33
            gallery=P.gallery_id(Int32(0),Int32(3));scene=P.gallery_id(Int32(1),Int32(3))
            @test P.set_number!(gallery,2.0)==1
            @test P.set_number!(scene,1.0)==1
            @test P.number_at(gallery)==2.0 && P.number_at(scene)==1.0
            @test P.set_bool!(gallery,true)==1 && P.bool_at(gallery)
            @test P.number_at(scene)==1.0
            p=P.record(gallery);P.store!(p,0,P.TEXT);P.store!(p,4,Int32(77));P.store!(p,8,Int32(88))
            @test P.set_number!(gallery,0.0)==1
            @test BrowserWire.released==Int32[77] && BrowserWire.freed==Int32[88]
            @test P.number_at(gallery)==0.0 && !P.bool_at(gallery)
            @test P.set_bool!(Int32(0),true)==0
        finally
            ccall(:munmap,Cint,(Ptr{Cvoid},Csize_t),mem,size)
        end
    end
end
