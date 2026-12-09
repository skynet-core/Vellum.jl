using Test
module BrowserWire
export workspace,handle,setprop,valueof,number,str,release,keep,call_handle,invoke,global_handle,module_handle,setindex_handle,keyeq,num,child,call_method,now_ms,submit_mesh,foreign
const values=Dict{Int32,Any}();const counter=Ref(Int32(100))
own(x)=(id=counter[];counter[]+=Int32(1);values[id]=x;id)
number(x::Float64)=own(x)
release(h::Int32)=nothing
child(h::Int32,k::Symbol)=own(values[h][k])
num(h::Int32,k::Symbol)=k===:length ? Float64(length(values[h])) : Float64(get(values[h],k,NaN))
setprop(h::Int32,::Val{k},v::Int32) where k=(values[h][k]=values[v];nothing)
call_handle(h::Int32,::Val{:test},arg::Int32)=Int32(4)
foreign(::Val{:_emval_get_property},::Type{Int32},h::Int32,i::Int32)=own(values[h][Int(values[i])+1])
end
module PortableProperties
const slots=zeros(250)
number_at(id::Int32)=slots[id]
end
for name in (:FractalClockKernel,:PaintGeometryKernel,:PortableGalleryChoices,:PortableGalleryInput,
             :PortableGalleryDate,:PortableGalleryViewport,:PortablePickerInput,:PortablePickerPaint,
             :PortableWidgetInput,:PortableWidgetRegistry,:PortableTableInput,:PortableText,
             :PortableNavigation,:PortableSettings,:PortableSettingsHover,:PortableClockInput,
             :PortableWindowManager,:PortablePanels,:PortableOptions,:PortableHTTP,:PortableGroups,
             :PortableModal)
 @eval module $name end
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_input.jl"))
@eval PortableInput font_pattern(slot::Int32,value::Val)::Int32=Int32(99)

@testset "Font metrics affect text, not geometry" begin
 P=PortableProperties;P.slots[104]=1.5;P.slots[105]=2.0;P.slots[106]=0.2;P.slots[107]=0.1
 P.slots[111]=3.0;P.slots[112]=2.0
 op(text;px=20.0,ty=10.0,mono=0.0,roundflag=0.0,shadow=0.0)=
  Dict{Symbol,Any}(:text=>text,:px=>px,:ty=>ty,:mono=>mono,:roundflag=>roundflag,:shadow=>shadow)
 rect=op("");round=op("",roundflag=1.0);shadow=op("",shadow=3.0)
 # Even malformed geometry carrying text must not be interpreted as a label.
 marked=op("text",roundflag=1.0);label=op("Hello");mono=op("Code",mono=1.0)
 ops=[rect,round,shadow,marked,label,mono]
 scene=BrowserWire.own(Dict(:ops=>ops));state=BrowserWire.own(Dict(:measure=>Dict()))
 PortableInput.font_metrics!(scene,state)
 @test all(o->o[:px]==20.0 && o[:ty]==10.0,(rect,round,shadow,marked))
 @test label[:px]==30.0 && label[:ty]==17.0
 @test mono[:px]==40.0 && mono[:ty]==14.0
end
