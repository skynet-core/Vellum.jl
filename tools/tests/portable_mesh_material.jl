# Native test double for the existing BrowserWire handle ABI. This test creates
# no browser code; it verifies ownership, material math and bound forwarding.
using Test
module BrowserWire
export handle,setprop,valueof,number,str,release,keep,call_handle,invoke,global_handle,module_handle,setindex_handle
const slots=Dict{Int32,Any}()
const nextid=Ref(Int32(0))
function owned(value)
    nextid[]+=1
    slots[nextid[]]=value
    return nextid[]
end
value(id)=slots[id]
handle(id::Int32,::Val{k}) where k=owned(get(value(id),k,nothing))
setprop(id::Int32,::Val{k},item::Int32) where k=(value(id)[k]=value(item);nothing)
valueof(id::Int32)=isnothing(value(id)) ? NaN : Float64(value(id))
number(x::Float64)=owned(x)
str(::Val{k}) where k=owned(String(k))
release(id::Int32)=(delete!(slots,id);nothing)
keep(id::Int32)=owned(value(id))
global_handle(::Val{:undefined})=owned(nothing)
function module_handle(::Val{k}) where k
    return owned(getproperty(Main.PortableMeshMaterial,k))
end
setindex_handle(id::Int32,index::Int32,item::Int32)=(value(id)[index+1]=value(item);nothing)
function call_handle(id::Int32,::Val{k},args::Int32...) where k
    target=value(id)
    if k===:toString
        return owned(string(Int(target);base=Int(value(args[1]))))
    elseif k===:padStart
        return owned(lpad(target,Int(value(args[1])),only(value(args[2]))))
    elseif k===:concat
        return owned(target*value(args[1]))
    elseif k===:bind
        captures=map(value,args[2:end])
        return owned(function (tail...)
            prefix=Int32[owned(x) for x in captures]
            try
                return target(prefix...,tail...)
            finally
                foreach(release,prefix)
            end
        end)
    end
    error("unexpected browser primitive $k")
end
invoke(id::Int32,args::Int32...)=value(id)(args...)
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_mesh_material.jl"))

@testset "Portable mesh material" begin
    calls=Any[]
    original=BrowserWire.owned((node,source,params)->begin
        push!(calls,(copy(BrowserWire.value(node)),copy(BrowserWire.value(params))))
        BrowserWire.owned(nothing)
    end)
    source=BrowserWire.owned(Dict{Symbol,Any}())
    params=BrowserWire.owned(collect(Float64,1:20))
    plain=BrowserWire.owned(Dict{Symbol,Any}(:mesh=>Dict{Symbol,Any}(),:solid=>"old",:additive=>true))
    baseline=length(BrowserWire.slots)
    result=PortableMeshMaterial.meshMaterialDraw(original,plain,source,params)
    BrowserWire.release(result)
    @test length(BrowserWire.slots)==baseline
    @test calls[end][1][:solid]=="old" && calls[end][2]==collect(Float64,1:20)
    tagged=BrowserWire.owned(Dict{Symbol,Any}(:mesh=>Dict{Symbol,Any}(:vellumRGB=>0xff8040,:vellumAlpha=>128,:vellumAdditive=>0)))
    result=PortableMeshMaterial.meshMaterialDraw(original,tagged,source,params)
    BrowserWire.release(result)
    node,uniform=calls[end]
    @test node[:solid]=="#ff8040" && node[:additive]==0
    @test uniform[17:20] ≈ [128/255,(128/255)^2,(64/255)*(128/255),128/255]
    BrowserWire.value(tagged)[:mesh]=Dict(:vellumRGB=>0xc4c4c4,:vellumAlpha=>0,:vellumAdditive=>1)
    result=PortableMeshMaterial.meshMaterialDraw(original,tagged,source,params)
    BrowserWire.release(result)
    node,uniform=calls[end]
    @test node[:solid]=="#c4c4c4" && node[:additive]==1
    @test uniform[17:20] ≈ [196/255,196/255,196/255,0]
    # A bound surface factory replaces only the device method and forwards
    # all original surface arguments through the bound Julia export.
    device=BrowserWire.owned(Dict{Symbol,Any}(:draw=>BrowserWire.value(original)))
    factory=BrowserWire.owned((target,canvas,dev)->BrowserWire.keep(dev))
    target=BrowserWire.owned("webgl2"); canvas=BrowserWire.owned(:canvas)
    bound=PortableMeshMaterial.bindSurface(factory)
    surface=BrowserWire.invoke(bound,target,canvas,device)
    @test BrowserWire.value(surface) === BrowserWire.value(device)
    wrapped=BrowserWire.handle(device,Val(:draw))
    result=BrowserWire.invoke(wrapped,tagged,source,params)
    BrowserWire.release(result)
    @test calls[end][1][:solid]=="#c4c4c4"
    foreach(BrowserWire.release,(wrapped,surface,bound,target,canvas,factory,device,tagged,plain,params,source,original))
    @test isempty(BrowserWire.slots)
end
