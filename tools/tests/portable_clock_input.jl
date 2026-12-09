using Test
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","fractal_clock_kernel.jl"))
module BrowserWire
using ..FractalClockKernel
export keyeq,handle,number,call_handle,valueof,release
const values=Dict{Int32,Any}();const next=Ref(Int32(100));const memory=Ref{Ptr{UInt8}}(C_NULL)
own(x)=(next[]+=1;values[next[]]=x;next[])
keyeq(h::Int32,k::Symbol,::Val{x}) where x=get(values[h],k,nothing)==String(x)
handle(h::Int32,::Val{:clockKernel})=own(:kernel)
number(x::Float64)=own(x)
valueof(h::Int32)=Float64(values[h])
release(h::Int32)=(delete!(values,h);nothing)
function call_handle(h::Int32,::Val{f},args::Int32...) where f
    a=map(x->values[x],args);p=memory[]
    v=f===:get ? FractalClockKernel.clock_get(p,Int32(a[1])) : f===:set ? FractalClockKernel.clock_set(p,Int32(a[1]),a[2]) : f===:drag ? FractalClockKernel.clock_drag(p,Int32(a[1]),a[2]) : f===:reset ? FractalClockKernel.clock_reset(p) : error("unexpected call")
    own(v)
end
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_clock_input.jl"))
const C=PortableClockInput;const K=FractalClockKernel
@testset "Julia Clock raw interaction" begin
    memory=zeros(UInt8,2048)
    GC.@preserve memory begin
        p=pointer(memory);BrowserWire.memory[]=p
        state=BrowserWire.own(Dict(:app=>"clock"));hit=BrowserWire.own(Dict(:key=>"app-clock-depth"))
        @test C.classify(hit,state)==12
        @test C.activate(state,Int32(1))==1 && K.clock_get(p,Int32(7))==1
        @test C.activate(state,Int32(2))==1 && K.clock_get(p,Int32(6))==1
        @test C.slider_pointer(state,Int32(12),75.,0.,100.)==1 && K.clock_get(p,Int32(2))==11
        @test C.key(state,Int32(12),Int32(36))==1 && K.clock_get(p,Int32(2))==0
        @test C.key(state,Int32(12),Int32(35))==1 && K.clock_get(p,Int32(2))==14
        @test C.slider_pointer(state,Int32(11),50.,0.,100.)==1 && K.clock_get(p,Int32(1))==2.5
        C.drag(state,Int32(0),10.);C.drag(state,Int32(1),50.)
        @test K.clock_get(p,Int32(8))≈0.4
        C.drag(state,Int32(3),50.);@test K.clock_get(p,Int32(8))==0
        C.key(state,Int32(4),Int32(39));@test K.clock_get(p,Int32(8))≈0.1
        C.activate(state,Int32(3));@test K.clock_get(p,Int32(8))==0 && K.clock_get(p,Int32(2))==9
        BrowserWire.release(hit);BrowserWire.release(state);@test isempty(BrowserWire.values)
    end
end
