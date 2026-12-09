# Verify the Julia-authored demo emits continuous batches through the wire ABI.
using Test
module BrowserWire
export keyeq,num,child,call_method,now_ms,submit_mesh,release,str,number,call_handle,setprop,workspace
const ops=Any[]
const surface=Ref(0xffffff)
const handles=Dict{Int32,Any}();const next_handle=Ref(Int32(100))
function own(v)
    n=next_handle[];next_handle[]+=Int32(1);handles[n]=v;return n
end
str(::Val{v}) where v=own(String(v))
number(v::Float64)=own(v)
function call_handle(p::Int32,::Val{name},args::Vararg{Int32}) where name
    values=map(a->handles[a],args);push!(ops,(name,values...));return own(Dict{Symbol,Any}())
end
setprop(h::Int32,::Val{name},v::Int32) where name=(handles[h][name]=handles[v];nothing)
const windows=Dict{Int32,NamedTuple}(1=>(key="dancing-strings",x=20.0,y=30.0,w=400.0,h=220.0,titleHeight=24.0),2=>(key="painting",x=0.0,y=0.0,w=0.0,h=0.0,titleHeight=0.0))
const states=Dict{Int32,NamedTuple}(3=>(theme="light",systemDark=0.0,app="paint3d",backend=0.0,dockLeftPixels=0.0,dockRightPixels=0.0),4=>(theme="dark",systemDark=0.0,app="other",backend=0.0,dockLeftPixels=0.0,dockRightPixels=0.0),6=>(theme="light",systemDark=0.0,app="paint3d",backend=1.0,dockLeftPixels=282.0,dockRightPixels=160.0))
keyeq(h::Int32,k::Symbol,::Val{v}) where v=String(getproperty(h in (Int32(1),Int32(2)) ? windows[h] : states[h],k))==String(v)
num(h::Int32,k::Symbol)=h==5 ? (k===:text ? 0.0 : k===:white ? Float64(surface[]) : k===:border ? 0x777777*1.0 : k===:selection ? 0x4488aa*1.0 : 0xdddddd*1.0) : Float64(getproperty(h in (Int32(1),Int32(2)) ? windows[h] : states[h],k))
child(::Int32,::Symbol)=Int32(5)
call_method(p::Int32,name::Symbol,args...)=(push!(ops,(name,args...));nothing)
now_ms()=1250.0
workspace()=Int32(262144)
submit_mesh(p::Int32,ptr::Int32,n::Int32,color::Int32,alpha::Int32,additive::Int32)=(push!(ops,(:mesh,ptr,n,color,alpha,additive));nothing)
release(h::Int32)=(delete!(handles,h);nothing)
end
module PortableSettings
draw(::Int32,::Int32,::Int32)=Int32(0)
end
module PortablePanels
const height=Ref(28.0)
toolbar_height()=height[]
draw(::Int32,::Int32,::Int32)=Int32(0)
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","fractal_clock_kernel.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","paint_geometry_kernel.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_canvas_demo.jl"))
@testset "Julia portable canvas drawing" begin
    mem=zeros(UInt8,Int(PaintGeometryKernel.WORKSPACE_SIZE))
    GC.@preserve mem begin
        p=pointer(mem)
        @test PortableCanvasDemo.draw_at(Int32(9),Int32(2),Int32(3),p)==0
        @test isempty(BrowserWire.ops)
        @test PortableCanvasDemo.draw_at(Int32(9),Int32(1),Int32(3),p)==1
        meshes=filter(o->o[1]===:mesh,BrowserWire.ops)
        @test length(meshes)==3
        @test all(o->o[3]>0 && o[4]==0 && o[5]==240 && o[6]==0,meshes)
        empty!(BrowserWire.ops)
        BrowserWire.surface[]=0x303030
        @test PortableCanvasDemo.draw_at(Int32(9),Int32(1),Int32(4),p)==1
        meshes=filter(o->o[1]===:mesh,BrowserWire.ops)
        @test length(meshes)==3 && all(o->o[4]==0xc4c4c4 && o[5]==0 && o[6]==1,meshes)
        empty!(BrowserWire.ops)
        @test PortableCanvasDemo.draw_app_at(Int32(9),Int32(4),800.0,600.0,1.0,p)==0
        @test isempty(BrowserWire.ops)
        @test PortableCanvasDemo.draw_app_at(Int32(9),Int32(3),800.0,600.0,1.0,p)==1
        @test any(o->o[1]===:mesh,BrowserWire.ops)
        hits=filter(o->o[1]===:hit,BrowserWire.ops)
        @test Set(o[2] for o in hits)==Set(["app-paint-canvas","app-paint-mode","app-paint-clear","app-paint-width","app-paint-color"])
        viewport=only(filter(o->o[2]=="app-paint-canvas",hits))[6:9]
        @test isempty(BrowserWire.handles)
        PortablePanels.height[]=56.0
        empty!(BrowserWire.ops)
        @test PortableCanvasDemo.draw_app_at(Int32(9),Int32(3),800.0,600.0,1.0,p)==1
        moved=only(filter(o->o[1]===:hit && o[2]=="app-paint-canvas",BrowserWire.ops))[6:9]
        @test moved==(viewport[1],viewport[2]+28,viewport[3],viewport[4]-28)
        PortablePanels.height[]=28.0
        empty!(BrowserWire.ops)
        @test PortableCanvasDemo.draw_app_at(Int32(9),Int32(6),1200.0,700.0,1.0,p)==1
        hits=filter(o->o[1]===:hit,BrowserWire.ops)
        @test all(o->o[6]>=282 && o[6]+o[8]<=1040 && o[7]>=28 && o[7]+o[9]<=700,hits)
        for width in (220.0,400.0,800.0)
            empty!(BrowserWire.ops)
            @test PortableCanvasDemo.draw_app_at(Int32(9),Int32(3),width,600.0,1.0,p)==1
            hits=filter(o->o[1]===:hit,BrowserWire.ops)
            @test all(o->o[6]>=0 && o[6]+o[8]<=width && o[7]>=28 && o[7]+o[9]<=600,hits)
        end
        empty!(BrowserWire.ops)
        @test PortableCanvasDemo.draw_app_at(Int32(9),Int32(3),40.0,80.0,1.0,p)==1
        @test isempty(BrowserWire.ops)
        PaintGeometryKernel.paint_set(p,Int32(2),7.0)
        PaintGeometryKernel.paint_set(p,Int32(3),1193046.0)
        PaintGeometryKernel.paint_pointer(p,Int32(0),150f0,200f0)
        PaintGeometryKernel.paint_pointer(p,Int32(2),200f0,210f0)
        empty!(BrowserWire.ops)
        @test PortableCanvasDemo.draw_app_at(Int32(9),Int32(3),800.0,600.0,1.0,p)==1
        @test any(o->o[1]===:mesh && o[4]==1193046,BrowserWire.ops)
        @test PaintGeometryKernel.paint_ui_pointer(p,Int32(0),754f0,76f0)==1
        @test PaintGeometryKernel.paint_ui_pointer(p,Int32(2),754f0,76f0)==2
        empty!(BrowserWire.ops)
        @test PortableCanvasDemo.draw_app_at(Int32(9),Int32(3),800.0,600.0,1.0,p)==1
        hits=filter(o->o[1]===:hit,BrowserWire.ops)
        # The shared picker overlays this anchor after the app painter returns.
        swatch=only(filter(o->o[2]=="app-paint-color",hits))
        @test swatch[6] <= 754 < swatch[6]+swatch[8]
        @test swatch[7] <= 76 < swatch[7]+swatch[9]
        @test only(filter(o->o[2]=="app-paint-canvas",hits))[6:9]==viewport
        @test isempty(BrowserWire.handles)
    end
end
