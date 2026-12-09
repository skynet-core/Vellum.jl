using Test
module BrowserWire
export workspace,handle,setprop,valueof,number,str,release,keep,call_handle,invoke,global_handle,module_handle,setindex_handle,keyeq,num,child,call_method,now_ms,submit_mesh,foreign
const values=Dict{Int32,Any}();const counter=Ref(Int32(100))
own(x)=(id=counter[];counter[]+=Int32(1);values[id]=x;id)
workspace()=Int32(262144)
str(::Val{v}) where v=own(String(v))
number(x::Float64)=own(x)
valueof(h::Int32)=Float64(values[h])
release(h::Int32)=(delete!(values,h);nothing)
child(h::Int32,k::Symbol)=own(values[h][k])
function num(h::Int32,k::Symbol)
 v=values[h]; k===:length && v isa AbstractString && return Float64(length(v));return Float64(get(v,k,NaN))
end
keyeq(h::Int32,k::Symbol,::Val{v}) where v=get(values[h],k,nothing)==String(v)
setprop(h::Int32,::Val{k},v::Int32) where k=(values[h][k]=values[v];nothing)
function call_handle(obj::Int32,::Val{k},args::Vararg{Int32,N}) where {k,N}
 v=values[obj];a=map(i->values[i],args)
 k===:toString && return own(string(v))
 k===:concat && return own(string(v,a[1]))
 k===:trimStart && return own(lstrip(v))
 if k===:slice
  chars=collect(v);firstidx=Int(a[1])+1;lastidx=length(a)>1 ? Int(a[2]) : length(chars)
  return own(join(chars[firstidx:lastidx]))
 elseif k===:charCodeAt
  return own(Float64(Int(collect(v)[Int(a[1])+1])))
 end
 if k===:measureText
  size=parse(Float64,first(split(v[:font],"px")));return own(Dict(:width=>length(a[1])*size*0.5))
 elseif k===:hit
  key,kind,value,label,x,y,w,h=a;item=Dict{Symbol,Any}(:key=>key,:kind=>kind,:value=>value,:label=>label,:sourceX=>x,:sourceY=>y,:sourceW=>w,:sourceH=>h,:x=>x,:y=>y,:w=>w,:h=>h)
  push!(v[:hits],item);return own(item)
 elseif k===:text || k===:code
  push!(v[:texts],(a...,k));return own(nothing)
 elseif k===:link
  return own(nothing)
 end
 error("unexpected call $k")
end
function call_method(obj::Int32,k::Symbol,args...)
 v=values[obj];a=map(x->x isa Val ? String(typeof(x).parameters[1]) : x,args)
 if k===:text || k===:code
  push!(v[:texts],(a...,k))
 else
  push!(v[:shapes],(k,a...))
 end
 nothing
end
end
module PortableProperties
const slots=zeros(Float64,255);slots[161:165]=[9,13,13,13,18]
gallery_id(which::Int32,field::Int32)=Int32(3)+Int32(19)*which+field-Int32(1)
number_at(id::Int32)=slots[id]
bool_at(id::Int32)=slots[id]!=0
set_number!(id::Int32,v::Float64)=(slots[id]=v;Int32(1))
set_bool!(id::Int32,v::Bool)=(slots[id]=v ? 1 : 0;Int32(1))
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","fractal_clock_kernel.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings_caret.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings_style.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_settings_typography.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_gallery_choices.jl"))
module PortableGalleryDetails
icon(args...)=nothing
date_popup(args...)=nothing
end
module PortableGalleryViewport
const height=Ref(0.0)
arrange!(content,viewport)=(height[]=content;0.0)
scrollbar!(args...)=nothing
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_gallery_layout.jl"))
function fixture(;which=0,width=360.0,scale=100.0,body=13.0,zoom=1.0,wrap=0.0,family=1.0,alignment="Left")
 PortableProperties.slots[162]=body;PortableProperties.slots[242]=wrap
 painter=Dict{Symbol,Any}(:c=>Dict(:text=>0.0,:link=>1.0,:control=>2.0,:selection=>3.0,:border=>4.0,:white=>5.0,:panel=>Float64(0xf8f8f8),:muted=>6.0),:hits=>Any[],:texts=>Any[],:shapes=>Any[])
 state=Dict{Symbol,Any}(:fontScale=>scale,:settingsProportionalScale=>family,:settingsMonospaceScale=>1.0,:measure=>Dict(:font=>""),:theme=>"light",:textAlign=>alignment,:galleryLink=>Dict())
 group=Dict{Symbol,Any}(:visible=>1.0,:interactive=>1.0,:expanded=>0.0,:combo=>0.0,:dateOpen=>0.0,:date=>"2024-01-01",:text=>"",:check=>0.0,:count=>0.0,:angle=>90.0,:low=>30.0,:high=>180.0,:toggle=>0.0)
 ph=BrowserWire.own(painter);sh=BrowserWire.own(state);gh=BrowserWire.own(group)
 PortableGalleryLayout.galleryDraw(ph,sh,gh,Int32(which),0.0,0.0,width,zoom,1000.0)
 return painter
end

@testset "Welcome horizontal alignment" begin
 for which in (0,1), (wrap,width) in ((0.0,600.0),(0.0,220.0),(0.0,150.0),(2.0,220.0),(3.0,220.0))
  function welcome(alignment)
   p=fixture(;which,width,wrap,scale=200.0,alignment)
   preview=only(filter(h->h[:key]=="welcome-preview",p[:hits]))
   filter(t->t[3]>=preview[:sourceY] && t[3]<preview[:sourceY]+preview[:sourceH] &&
             t[2]>=preview[:sourceX] && t[7]===:text,p[:texts])
  end
  left=welcome("Left"); center=welcome("Center"); right=welcome("Right")
  @test !isempty(left)
  @test length(left)==length(center)==length(right)
  @test all(l[1]==c[1]==r[1] && l[2]<=c[2]<=r[2] for (l,c,r) in zip(left,center,right))
  @test any(l[2]<c[2]<r[2] for (l,c,r) in zip(left,center,right))
  @test all(t[1]==rstrip(t[1]) for t in left)
  if which==0
   # The scrollbar's hit area starts 11 pixels from the right edge.
   @test all(t[2]+length(t[1])*13.0<=width-11.0+1e-8 for t in right)
  end
 end
 gallery=fixture(width=360.0);scene=fixture(which=1,width=360.0)
 preview(p)=only(filter(h->h[:key]=="welcome-preview",p[:hits]))
 @test preview(scene)[:sourceW]-preview(gallery)[:sourceW]≈5.0
end
@testset "Gallery layout measures text before painting" begin
 normal=fixture();large=fixture(body=30.0)
 gethit(p,key)=only(filter(h->h[:key]==key,p[:hits]))
 nr=gethit(normal,"radio0");lr=gethit(large,"radio0");ls=gethit(large,"select0");combo=gethit(large,"combo")
 @test lr[:sourceH]>nr[:sourceH]
 @test gethit(large,"check")[:sourceH]≈gethit(normal,"check")[:sourceH]
 @test gethit(large,"click")[:sourceH]≈gethit(normal,"click")[:sourceH]
 @test ls[:sourceY]>=maximum(gethit(large,"radio$i")[:sourceY]+gethit(large,"radio$i")[:sourceH] for i in 0:2)
 @test combo[:sourceY]>=maximum(gethit(large,"select$i")[:sourceY]+gethit(large,"select$i")[:sourceH] for i in 0:2)
 @test gethit(large,"radio1")[:sourceW]>gethit(normal,"radio1")[:sourceW]
 @test gethit(large,"radio0")[:value]==0.0 && gethit(large,"radio1")[:value]==1.0
 scene=fixture(which=1,width=260.0,body=30.0,zoom=0.75)
 @test gethit(scene,"select0")[:sourceY]>=gethit(scene,"radio0")[:sourceY]+gethit(scene,"radio0")[:sourceH]
 @test all(h->h[:sourceW]>=0 && h[:sourceH]>=0,scene[:hits])
 @test gethit(scene,"select0")[:sourceH]≈lr[:sourceH]*0.75
end

@testset "Measured footer and welcome wrapping" begin
 gethit(p,key)=only(filter(h->h[:key]==key,p[:hits]))
 normal=fixture(width=360.0);normal_height=PortableGalleryViewport.height[]
 narrow=fixture(width=174.0,scale=150.0,family=1.2);narrow_height=PortableGalleryViewport.height[]
 visible=gethit(narrow,"visible");interactive=gethit(narrow,"interactive");docs=gethit(narrow,"docs")
 @test interactive[:sourceY]>=visible[:sourceY]+visible[:sourceH] || interactive[:sourceX]>=visible[:sourceX]+visible[:sourceW]
 opacity=only(filter(t->t[1]=="1.00  Opacity",narrow[:texts]))
 @test opacity[3]>=interactive[:sourceY]+interactive[:sourceH] || opacity[2]>=interactive[:sourceX]+interactive[:sourceW]
 @test docs[:sourceY]>=interactive[:sourceY]+interactive[:sourceH]
 @test docs[:sourceX]>=0 && docs[:sourceX]+docs[:sourceW]<=174.0
 @test narrow_height>normal_height
 @test interactive[:sourceW]>gethit(normal,"interactive")[:sourceW]
 wrapped=fixture(width=220.0,scale=200.0,wrap=2.0);wrapped_height=PortableGalleryViewport.height[]
 preview=gethit(wrapped,"welcome-preview");next=gethit(wrapped,"text")
 @test next[:sourceY]>=preview[:sourceY]+preview[:sourceH]
 lines=filter(t->t[3]>=preview[:sourceY] && t[3]<preview[:sourceY]+preview[:sourceH] && t[2]>=90.0 && t[7]===:text,wrapped[:texts])
 @test length(lines)>2
 @test all(t->t[4]==13.0, lines)
 @test preview[:sourceH]≈length(lines)*(26.0+2.0)+2.0
 default=fixture(width=220.0,scale=200.0,wrap=0.0)
 @test gethit(default,"welcome-preview")[:sourceH]≈preview[:sourceH]
 single=fixture(width=220.0,scale=200.0,wrap=1.0)
 @test wrapped_height-PortableGalleryViewport.height[]≈preview[:sourceH]-gethit(single,"welcome-preview")[:sourceH]
 @test gethit(single,"text")[:sourceY]<next[:sourceY]
 for mode in (1.0,3.0)
  result=fixture(width=220.0,scale=200.0,wrap=mode)
  @test gethit(result,"text")[:sourceY]==gethit(single,"text")[:sourceY]
 end
end

@testset "Scaled Gallery captions and numeric controls" begin
 gethit(p,key)=first(filter(h->h[:key]==key,p[:hits]))
 for which in (0,1), width in (220.0, 600.0)
  p=fixture(which=which,width=width,scale=200.0)
  combo=gethit(p,"combo"); angle=gethit(p,"angle")
  caption=filter(t->strip(t[1]) in ("Take your pick","Take your","Take","your","your pick","pick"),p[:texts])
  @test !isempty(caption)
  @test all(t->t[3]<angle[:sourceY] && t[2]+t[6]<=width,caption)
  @test angle[:sourceY]>=combo[:sourceY]+combo[:sourceH]
  click=gethit(p,"click")
  clicktext=first(filter(t->t[1]=="Click me!" && t[3]>=click[:sourceY] && t[3]<=click[:sourceY]+click[:sourceH],p[:texts]))
  @test clicktext[6]>=length("Click me!")*26*0.5
  badge=gethit(p,"drag")
  badgetext=first(filter(t->t[1]=="90.0°",p[:texts]))
  @test badgetext[6]>=length("90.0°")*26*0.5
  @test badge[:sourceW]>=badgetext[6]+12
 end
 wide=fixture(width=600.0,scale=200.0)
 narrow=fixture(width=220.0,scale=200.0)
 @test length(filter(t->strip(t[1]) in ("Take your pick","Take your","Take","your","your pick","pick"),narrow[:texts]))>1
 @test only(filter(t->t[1]=="Take your pick",wide[:texts]))[3]<gethit(wide,"combo")[:sourceY]+gethit(wide,"combo")[:sourceH]
end
