using Test
module BrowserWire
export num,keyeq,number,release,module_handle,call_handle
const state=Ref((demo=1.0,panelOnly=0.0,app="demos"));const calls=Ref(0)
num(::Int32,k::Symbol)=getproperty(state[],k)
keyeq(::Int32,k::Symbol,::Val{v}) where v=getproperty(state[],k)==String(v)
number(::Float64)=Int32(4)
release(::Int32)=nothing
invoke(args...)=(calls[]+=1;Int32(0))
module_handle(x)=Int32(0)
call_handle(args...)=Int32(0)
end
module PortableCanvasDemo
end
module PortableHTTP
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_app_driver.jl"))
@testset "demo chrome routing" begin
 for (state,w,expected) in (((demo=1.0,panelOnly=0.0,app="demos"),1200.0,1),((demo=1.0,panelOnly=0.0,app="paint3d"),1200.0,0),((demo=1.0,panelOnly=0.0,app="demos"),800.0,0),((demo=0.0,panelOnly=0.0,app="demos"),1200.0,0),((demo=1.0,panelOnly=1.0,app="demos"),1200.0,0))
  BrowserWire.state[]=state;BrowserWire.calls[]=0
  PortableAppDriver.demoChromeFrame(Int32(1),Int32(2),Int32(3),Int32(4),w,600.0,1.0)
  @test BrowserWire.calls[]==expected
 end
end
