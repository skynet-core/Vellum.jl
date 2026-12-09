using Test
module BrowserWire
export keyeq
const objects=Dict{Int32,Any}()
keyeq(h::Int32,k::Symbol,::Val{x}) where x=get(objects[h],k,nothing)==String(x)
end
module PortableProperties
const values=Dict{Int32,Float64}(160=>0,161=>9,162=>13,163=>13,164=>13,165=>18,166=>0,167=>0,168=>0,169=>0,170=>0,215=>0,216=>0,217=>0,241=>0,242=>0)
number_at(i::Int32)=get(values,i,NaN)
bool_at(i::Int32)=number_at(i)!=0
set_bool!(i::Int32,x::Bool)=(values[i]=x;Int32(1))
set_number!(i::Int32,x::Float64)=(values[i]=x;Int32(1))
end
module PortableSettingsStyle end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings_typography.jl"))
const T=PortableSettingsTypography
@testset "semantic typography" begin
    @test T.size(T.BODY,13.0)==13.0
    @test T.mono(T.MONO) && !T.mono(T.BODY)
    BrowserWire.objects[Int32(1)]=Dict(:key=>"text-size-body")
    @test T.classify(Int32(1))==152
    T.activate(Int32(152))
    @test T.size(T.BODY,13.0)==14.0
    T.activate(Int32(157));T.activate(Int32(157))
    @test T.mono(T.BODY)
    T.activate(Int32(232)); @test PortableProperties.number_at(Int32(241))==1.0
    T.activate(Int32(233)); @test PortableProperties.number_at(Int32(242))==1.0
    T.activate(Int32(229)); @test !T.mono(T.MONO)
    T.activate(Int32(229)); @test T.mono(T.BODY)
    T.activate(Int32(229)); @test !T.mono(T.BODY) == false
    T.activate(Int32(230)); @test T.effective_role(T.BODY)==T.SMALL
    T.activate(Int32(231)); @test T.baseline(T.BODY,20.0,13.0)==13.0
    T.activate(Int32(161))
    @test T.size(T.BODY,13.0)==9.0 && !T.mono(T.BODY)
end
