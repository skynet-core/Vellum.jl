using Test
module BrowserWire
export keyeq
const objects=Dict{Int32,Any}()
keyeq(h::Int32,k::Symbol,::Val{x}) where x=get(objects[h],k,nothing)==String(x)
end
module PortableProperties
const values=Dict{Int32,Any}(185=>false,186=>1.5,187=>5000268.0,188=>true,189=>500.0,190=>500.0)
bool_at(i::Int32)=values[i]===true
number_at(i::Int32)=Float64(values[i])
set_bool!(i::Int32,x::Bool)=(values[i]=x;Int32(1))
set_number!(i::Int32,x::Float64)=(values[i]=x;Int32(1))
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings_caret.jl"))
const C=PortableSettingsCaret
@testset "portable text cursor settings" begin
    BrowserWire.objects[Int32(1)]=Dict(:key=>"caret_width_up")
    @test C.classify(Int32(1))==112
    @test C.activate(Int32(112))==1 && C.width()==2.0
    old=UInt32(C.color());C.activate(Int32(114));@test UInt32(C.color())==old+UInt32(0x10000)
    C.activate(Int32(119));@test !C.blink()
    C.activate(Int32(120));@test C.on_ms()==400.0
    for _ in 1:20;C.activate(Int32(122));end
    @test C.off_ms()==100.0
    C.activate(Int32(110));@test C.height()==192.0
end
