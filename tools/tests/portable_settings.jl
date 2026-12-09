using Test
module BrowserWire
export keyeq
const objects=Dict{Int32,Any}()
keyeq(h::Int32,k::Symbol,::Val{x}) where x=get(objects[h],k,nothing)==String(x)
end
module PortableProperties
const values=Dict{Int32,Any}()
settings_id(i::Int32)=Int32(50)+i
diagnostic_id(i::Int32)=Int32(68)+i
bool_at(i::Int32)=get(values,i,false)==true
number_at(i::Int32)=Float64(get(values,i,NaN))
set_bool!(i::Int32,x::Bool)=(values[i]=x;Int32(1))
set_number!(i::Int32,x::Float64)=(values[i]=x;Int32(1))
end
module PortableNavigation
const THEME=Int32(2);const RENDERER=Int32(4)
end
module PortableSettingsTypography
height()=0.0
classify(hit::Int32)=Int32(0)
activate(id::Int32)=Int32(0)
end
module PortableSettingsStyle
height()=0.0
classify(hit::Int32)=Int32(0)
activate(id::Int32)=Int32(0)
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings_hover.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings_extra.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings.jl"))
const S=PortableSettings;const P=PortableProperties
@testset "Julia Settings and diagnostic controls" begin
    BrowserWire.objects[Int32(1)]=Dict(:win=>"settings",:key=>"text-scale")
    @test S.classify(Int32(1))==11
    BrowserWire.objects[Int32(1)][:key]="settings-renderer-webgpu"
    @test S.classify(Int32(1))==19
    BrowserWire.objects[Int32(1)]=Dict(:win=>"grid-test",:key=>"diagnostic-grid-up")
    @test S.classify(Int32(1))==31
    @test S.activate(Int32(1),Int32(0),Int32(0),Int32(0),0.,0.,Int32(0))==1
    @test P.bool_at(P.settings_id(Int32(1)))
    for (field,value) in ((6,100.),(7,80.),(8,120.),(9,5.));P.set_number!(P.settings_id(Int32(field)),value);end
    @test S.slider!(75.,0.,100.)==1 && S.scalar(6)==110.
    @test S.slider_key!(Int32(36))==1 && S.scalar(6)==80.
    @test S.slider_key!(Int32(35))==1 && S.scalar(6)==120.
    @test S.slider_key!(Int32(37))==1 && S.scalar(6)==115.
    @test S.slider!(1.,0.,0.)==0
    P.set_number!(P.settings_id(Int32(17)),0.);P.set_number!(P.settings_id(Int32(18)),50.)
    @test S.wheel!(70.)==1 && S.scalar(17)==50.
    @test S.wheel!(3.)==0
    P.set_number!(P.diagnostic_id(Int32(1)),3.)
    for _ in 1:10;S.activate(Int32(31),Int32(0),Int32(0),Int32(0),0.,0.,Int32(0));end
    @test P.number_at(P.diagnostic_id(Int32(1)))==6.
    for _ in 1:10;S.activate(Int32(30),Int32(0),Int32(0),Int32(0),0.,0.,Int32(0));end
    @test P.number_at(P.diagnostic_id(Int32(1)))==1.
end

@testset "Settings option and font reducers" begin
    E=PortableSettingsExtra
    for (slot,value) in ((98,2.0),(100,1.0),(104,1.0),(105,1.0),(106,0.0),(107,0.0))
        P.set_number!(Int32(slot),value)
    end
    P.set_bool!(Int32(99),false)
    BrowserWire.objects[Int32(1)]=Dict(:win=>"settings",:key=>"opt_passes_up")
    @test S.classify(Int32(1))==201
    @test S.activate(Int32(201),Int32(0),Int32(0),Int32(0),0.,0.,Int32(0))==1
    @test P.number_at(Int32(98))==3.0
    @test E.activate(Int32(202))==1 && P.bool_at(Int32(99))
    @test E.activate(Int32(209))==1 && P.number_at(Int32(104))≈1.05
    @test E.activate(Int32(212))==1 && P.number_at(Int32(106))≈-0.05
    @test E.activate(Int32(222))==0
    P.set_bool!(Int32(108),false);P.set_bool!(Int32(109),false);P.set_bool!(Int32(110),false)
    @test E.font_height()==72.0
    @test E.activate(Int32(216))==1 && E.font_height()==226.0
    P.set_number!(Int32(112),3.0)
    @test E.activate(Int32(219))==1 && P.number_at(Int32(112))==0.0
    @test E.activate(Int32(221))==1 && P.number_at(Int32(98))==2.0 && !P.bool_at(Int32(99))
end

@testset "Hover preference reducers" begin
    H=PortableSettingsHover
    P.set_number!(Int32(243),200.0);P.set_number!(Int32(244),100.0)
    P.set_bool!(Int32(245),false);P.set_number!(Int32(246),2.0)
    BrowserWire.objects[Int32(1)]=Dict(:win=>"settings",:key=>"hover_duration_up")
    @test S.classify(Int32(1))==235
    @test H.activate(Int32(235))==1 && P.number_at(Int32(243))==250.0
    @test H.activate(Int32(236))==1 && P.number_at(Int32(244))==50.0
    @test H.activate(Int32(238))==1 && P.bool_at(Int32(245))
    @test H.activate(Int32(239))==1 && P.number_at(Int32(246))==0.0
    @test H.activate(Int32(239))==1 && P.number_at(Int32(246))==1.0
    @test H.activate(Int32(239))==1 && P.number_at(Int32(246))==2.0
    @test H.easing(0.5,0.0)==0.5 && H.easing(0.5,1.0)==0.75 && H.easing(0.5,2.0)==0.25
end
