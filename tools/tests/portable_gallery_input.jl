using Test
module BrowserWire
end
module PortableProperties
const values=Dict{Int32,Float64}()
const ROOT_SYNC=Int32(1);const ROOT_THEME=Int32(2)
gallery_id(which::Int32,field::Int32)=Int32(3)+which*Int32(19)+field-Int32(1)
number_at(id::Int32)=get(values,id,0.0)
bool_at(id::Int32)=number_at(id)!=0.0
set_number!(id::Int32,v::Float64)=(values[id]=v;Int32(1))
set_bool!(id::Int32,v::Bool)=(values[id]=v ? 1.0 : 0.0;Int32(1))
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_gallery_input.jl"))
const GI=PortableGalleryInput
const P=PortableProperties
@testset "Gallery retained input transitions" begin
    g=Int32(0);s=Int32(1)
    P.set_number!(P.gallery_id(g,Int32(6)),250.0)
    P.set_number!(P.gallery_id(g,Int32(5)),90.0)
    @test GI.button!(g,Int32(2))==1 && P.bool_at(P.gallery_id(g,Int32(2)))
    @test GI.button!(g,Int32(7))==1 && P.number_at(P.gallery_id(g,Int32(7)))==1
    @test !P.bool_at(P.gallery_id(s,Int32(2)))
    @test GI.slider_pointer!(g,Int32(5),100.0,0.0,100.0)==1
    @test P.number_at(P.gallery_id(g,Int32(5)))==250
    @test GI.slider_pointer!(g,Int32(6),0.0,0.0,100.0)==1
    @test P.number_at(P.gallery_id(g,Int32(6)))==250
    @test GI.slider_key!(g,Int32(4),Int32(35))==1
    @test P.number_at(P.gallery_id(g,Int32(4)))==360
    @test GI.button!(g,Int32(4))==1 && P.number_at(P.gallery_id(g,Int32(4)))==0
    @test GI.slider_value!(g,Int32(4),2.5)==1
    @test P.number_at(P.gallery_id(g,Int32(4)))==3
    @test GI.slider_pointer!(g,Int32(4),50.0,0.0,200.0)==1
    @test P.number_at(P.gallery_id(g,Int32(4)))==90
    @test GI.slider_pointer!(g,Int32(4),0.0,0.0,0.0)==0
    @test GI.slider_pointer!(g,Int32(4),NaN,0.0,10.0)==0
end
