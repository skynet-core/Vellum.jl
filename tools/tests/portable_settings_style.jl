using Test
module BrowserWire
export keyeq,child,num,number,setprop,release,global_handle
const objects=Dict{Int32,Any}()
keyeq(h::Int32,k::Symbol,::Val{x}) where x=get(objects[h],k,nothing)==String(x)
const nextid=Ref(Int32(10))
function own(x);nextid[]+=1;objects[nextid[]]=x;nextid[];end
child(h::Int32,k::Symbol)=own(objects[h][k])
num(h::Int32,k::Symbol)=Float64(k==:length ? length(objects[h]) : get(objects[h],k,NaN))
number(x::Float64)=own(x)
setprop(h::Int32,::Val{k},v::Int32) where k=(objects[h][k]=objects[v])
release(::Int32)=nothing
foreign(::Val{:_emval_get_property},::Type{Int32},h::Int32,i::Int32)=own(objects[h][Int(objects[i])+1])
global_handle(::Val{:Object})=Int32(5)
invoke(::Int32)=own(Dict{Symbol,Any}())
end
module PortableProperties
const values=Dict{Int32,Any}(90=>0.0,91=>0.0,92=>true,96=>0.0,97=>0.0,119=>0.0,120=>true,121=>0.0)
bool_at(i::Int32)=get(values,i,false)==true
number_at(i::Int32)=Float64(get(values,i,NaN))
set_bool!(i::Int32,x::Bool)=(values[i]=x;Int32(1))
set_number!(i::Int32,x::Float64)=(values[i]=x;Int32(1))
end
module PortableSettingsCaret
height()=0.0
classify(::Int32)=Int32(0)
activate(::Int32)=Int32(0)
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings_style.jl"))
const S=PortableSettingsStyle;const P=PortableProperties
@testset "Gallery style controls" begin
    for (key,id) in (("style-choice-color",60),("style-choice-spacing",61),("style-choice-focus",62))
        BrowserWire.objects[Int32(1)]=Dict(:key=>key)
        @test S.classify(Int32(1))==id
    end
    for value in (1.,2.,3.,0.)
        @test S.activate(Int32(60))==1 && P.number_at(Int32(90))==value
    end
    @test S.activate(Int32(61))==1 && P.number_at(Int32(91))==8.
    @test S.activate(Int32(61))==1 && P.number_at(Int32(91))==0.
    @test S.activate(Int32(62))==1 && !P.bool_at(Int32(92))
    @test S.activate(Int32(62))==1 && P.bool_at(Int32(92))
    @test S.activate(Int32(63))==1 && P.bool_at(Int32(93))
    @test S.activate(Int32(66))==1 && P.number_at(Int32(96))==10.
    @test S.activate(Int32(67))==1 && P.number_at(Int32(97))==3.
    @test S.activate(Int32(68))==0
end

@testset "Desktop palette roles" begin
    for i in 113:118;P.set_number!(Int32(i),-1.0);end
    P.set_number!(Int32(113),1122867.0);P.set_number!(Int32(116),4478310.0)
    dark=BrowserWire.objects[S.drawPalette(Int32(6))]
    @test dark[:window]==1122867.0 && dark[:panel]==Float64(0x252525)
    @test dark[:text]==4478310.0 && dark[:control]==Float64(0x454545)
    light=BrowserWire.objects[S.drawPalette(Int32(8))]
    @test light[:window]==Float64(0xf8f8f8) && light[:panel]==Float64(0xf8f8f8)
    @test light[:text]==Float64(0x333333) && light[:control]==Float64(0xe4e4e4)
    P.set_number!(Int32(113),-1.0)
    @test BrowserWire.objects[S.drawPalette(Int32(8))][:window]==Float64(0xf8f8f8)
end

@testset "Editable RGB and resets" begin
    for i in 113:118;P.set_number!(Int32(i),-1.0);end
    P.set_bool!(Int32(120),true)
    @test S.activate(Int32(73))==1 && S.selected_index()==3
    old=S.color_value(Int32(3))
    @test S.activate(Int32(78))==1 && S.color_value(Int32(3))==old+65536.0
    @test S.activate(Int32(79))==1 && S.color_value(Int32(3))==old+65536.0-256.0
    @test S.channel_pointer!(Int32(96),75.0,0.0,100.0)==1
    @test (Base.unsafe_trunc(UInt32,S.color_value(Int32(3)))>>16)&0xff == 191
    @test S.channel_key!(Int32(96),Int32(36))==1 && S.color_value(Int32(3))<65536.0
    @test S.activate(Int32(83))==1 && S.color_value(Int32(3))==old
    P.set_number!(Int32(115),123.0)
    @test S.activate(Int32(76))==1 && P.number_at(Int32(115))==-1.0
    P.set_number!(Int32(91),3.0)
    @test S.activate(Int32(85))==1 && P.number_at(Int32(91))==4.0
    @test S.activate(Int32(88))==1 && P.number_at(Int32(121))==1.0
    @test S.activate(Int32(86))==1 && P.number_at(Int32(91))==0.0 && P.number_at(Int32(121))==0.0
end

@testset "Numeric geometry settings" begin
    P.set_number!(Int32(96),0.0);P.set_number!(Int32(97),0.0)
    @test S.activate(Int32(132))==1 && P.number_at(Int32(96))==15.0
    @test S.activate(Int32(133))==1 && P.number_at(Int32(97))==5.0
    for (slot,value) in ((234,10.),(235,10.),(236,10.),(237,0.),(238,0.),(239,5.),(240,6.))
        P.set_number!(Int32(slot),value)
    end
    for (id,slot,value) in ((136,234,11.),(138,235,11.),(140,236,11.),(142,237,1.),(144,238,10.),(146,239,6.),(148,240,7.))
        @test S.activate(Int32(id))==1 && P.number_at(Int32(slot))==value
    end
    @test S.slider_geometry(370.0,1.0)==(20.0,6.0)
    @test S.activate(Int32(86))==1
    @test S.slider_geometry(370.0,1.0)==(200.0,5.0)
    @test [P.number_at(Int32(i)) for i in 234:240]==[10.,10.,10.,0.,0.,5.,6.]
end
