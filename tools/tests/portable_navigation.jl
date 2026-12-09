using Test
module BrowserWire
export str,release,keep,number,num,handle,setprop,keyeq,call_handle,global_handle,module_handle,invoke,workspace
const objects=Dict{Int32,Any}();const serial=Ref(Int32(20));const memory=Ref(Int32(0))
workspace()=memory[]
own(x)=(serial[]+=1;objects[serial[]]=x;serial[])
str(::Val{x}) where x=own(String(x))
release(h::Int32)=(delete!(objects,h);nothing)
keep(h::Int32)=h
number(x::Float64)=own(x)
num(h::Int32,k::Symbol)=Float64(get(objects[h],k,NaN))
keyeq(h::Int32,k::Symbol,::Val{x}) where x=get(objects[h],k,nothing)==String(x)
handle(h::Int32,::Val{k}) where k=own(get(objects[h],k,nothing))
setprop(h::Int32,::Val{k},v::Int32) where k=(objects[h][k]=objects[v];nothing)
invoke(h::Int32)=own(objects[h]())
end
module PortableProperties
const values=Dict{Int32,Any}();const ROOT_THEME=Int32(2);const ROOT_SYNC=Int32(1)
root_nav_id(n::Int32)=Int32(40)+n
bool_at(id::Int32)=get(values,id,false)==true
number_at(id::Int32)=Float64(get(values,id,NaN))
set_bool!(id::Int32,v::Bool)=(values[id]=v;Int32(1))
set_number!(id::Int32,v::Float64)=(values[id]=v;Int32(1))
writeProperty(id::Int32,h::Int32)=(values[id]=Main.BrowserWire.objects[h];Int32(1))
end
module PortableWindowManager
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_windows.jl"))
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_navigation.jl"))
const N=PortableNavigation;const P=PortableProperties;const W=PortableWindowManager
@testset "Julia desktop navigation" begin
    state=BrowserWire.own(Dict(:app=>"demos"))
    for (kind,key,value,family,id) in (("apptab","app-clock","clock",N.APP,3),
            ("button","theme-dark","dark",N.THEME,2), ("radio","continuous","",N.MODE,2),
            ("renderer","renderer-webgl2","webgl2",N.RENDERER,2),
            ("organize","organize-picker","",N.ORGANIZE,1))
        hit=BrowserWire.own(Dict(:win=>"",:kind=>kind,:key=>key,:value=>value))
        @test N.classify(hit,Int32(0))==N.packed(family,Int32(id))
        BrowserWire.objects[hit][:win]="gallery"
        @test N.classify(hit,Int32(0))==0
        BrowserWire.release(hit)
    end
    @test N.activate(N.MODE,Int32(2),state,Int32(0),Int32(0),1920.,936.,Int32(0))==1
    @test P.bool_at(P.root_nav_id(Int32(5)))
    @test N.activate(N.MODE,Int32(1),state,Int32(0),Int32(0),1920.,936.,Int32(0))==1
    @test !P.bool_at(P.root_nav_id(Int32(5)))
    N.activate(N.THEME,Int32(1),state,Int32(0),Int32(0),1920.,936.,Int32(0))
    @test P.values[P.ROOT_THEME]=="system" && P.bool_at(P.ROOT_SYNC)
    N.activate(N.THEME,Int32(2),state,Int32(0),Int32(0),1920.,936.,Int32(0))
    @test P.values[P.ROOT_THEME]=="dark" && !P.bool_at(P.ROOT_SYNC)
    N.activate(N.APP,Int32(2),state,Int32(0),Int32(0),1920.,936.,Int32(0))
    @test P.values[P.root_nav_id(Int32(1))]=="http" && !P.bool_at(P.root_nav_id(Int32(3)))
    N.activate(N.APP,Int32(1),state,Int32(0),Int32(0),320.,700.,Int32(0))
    @test P.bool_at(P.root_nav_id(Int32(3)))
    P.set_number!(P.root_nav_id(Int32(7)),5.0);P.set_number!(P.root_nav_id(Int32(8)),100.0)
    @test N.wheel(40.0,false,2.0)==1 && P.number_at(P.root_nav_id(Int32(7)))==25.0
    @test N.wheel(100.0,false,2.0)==1 && P.number_at(P.root_nav_id(Int32(7)))==50.0
    @test N.wheel(100.0,false,2.0)==0
    if Sys.islinux() && Sys.ARCH===:x86_64
    arena=ccall(:mmap,Ptr{UInt8},(Ptr{Cvoid},Csize_t,Cint,Cint,Cint,Clong),C_NULL,14_000_000,3,0x22|0x40,-1,0)
    arena==Ptr{UInt8}(-1) && error("mmap failed")
    BrowserWire.memory[]=reinterpret(Int32,UInt32(UInt(arena)))
    refresh=Ref(0);invalid=BrowserWire.own(()->(refresh[]+=1))
    stateobj=BrowserWire.objects[state];stateobj[:rendererMessage]="old"
    result=BrowserWire.own(Dict(:ok=>true,:superseded=>false))
    @test N.navRendererResult(state,invalid,result)==result
    @test stateobj[:rendererMessage]=="" && refresh[]==1
    BrowserWire.objects[result]=Dict(:ok=>false,:superseded=>false,:error=>"unsupported")
    N.navRendererResult(state,invalid,result)
    @test stateobj[:rendererMessage]=="unsupported" && refresh[]==2
    BrowserWire.objects[result]=Dict(:ok=>false,:superseded=>true,:error=>"stale")
    N.navRendererResult(state,invalid,result)
    @test stateobj[:rendererMessage]=="unsupported" && refresh[]==2
    BrowserWire.release(result);BrowserWire.release(invalid)
    ccall(:munmap,Cint,(Ptr{Cvoid},Csize_t),arena,14_000_000)
    else
        @test_skip false # Native bridge uses Wasm's 32-bit linear-memory addresses.
    end
    records=zeros(Float64,32+7*16);records[1]=1920;records[2]=936;records[3]=0;records[4]=7
    GC.@preserve records begin
        p=pointer(records)
        for i in Int32(1):Int32(7)
            b=W.pw_base(i);W.pw_store!(p,b+7,3);N.nav_default!(p,i,1920.,936.,1.)
            @test W.pw_flags(p,b)==3 && W.pw_load(p,b+6)==i
        end
        b=W.pw_base(Int32(2));@test W.pw_load(p,b+2)==695 && W.pw_load(p,b+4)==360
        N.nav_default!(p,Int32(2),320.,700.,1.)
        @test W.pw_load(p,b+2)==8 && W.pw_load(p,b+4)==304
    end
    BrowserWire.release(state)
end
