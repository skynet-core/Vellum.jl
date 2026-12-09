using Test, Vellum, VellumScene3D

"""A small effect used through the public portable Julia interface."""
const SCENE_TEST_EFFECT = @scene_effect function test_brighten(color::UInt32,id::UInt32,x::UInt32,y::UInt32,p0::UInt32,p1::UInt32,p2::UInt32,p3::UInt32)::UInt32
    red::UInt32 = min(effect_red(color)+min(p0,UInt32(255)),UInt32(255))
    return effect_rgb(red,effect_green(color),effect_blue(color))
end

"""One triangle and its CPU surface, created without loading Vulkan."""
function effect_fixture()
    canvas = Canvas(size=(32,24))
    camera,instance = transaction!(canvas) do edit
        lens = resource!(edit,:camera,Camera((0,0,0),(0,0,1),(0,1,0)))
        mesh = resource!(edit,:mesh,Mesh(((-1,-1,2),(1,-1,2),(0,1,2)),((1,2,3),)))
        color = resource!(edit,:material,Material(80,50,30))
        lens,Instance(7,mesh,color)
    end
    return Scene(snapshot(canvas),camera,(instance,))
end

@testset "Public CPU scene effects" begin
    scene = effect_fixture()
    backend = SceneCPU()
    surface = make_surface(backend,(32,24);effect=SCENE_TEST_EFFECT)
    try
        set_effect_params!(surface,(20,0,0,0))
        ticket = submit!(backend,surface,scene)
        @test_throws ModelError set_effect_params!(surface,(30,0,0,0))
        wait(ticket)
        @test pick(ticket,16,12).id==7
        @test collect(codeunits(detached_image(ticket).pixels.bytes))[4*(12*32+16)+1:4*(12*32+16)+4] == [100,50,30,255]
        prior = detached_image(ticket).pixels.bytes
        set_effect_params!(surface,(0,0,0,0))
        next = wait(submit!(backend,surface,scene))
        @test detached_image(next).pixels.bytes != prior
        @test pick(next,16,12)==(id=7,depth=2.0)
        @test_throws ArgumentError set_effect_params!(surface,(0,0,0,typemax(UInt64)))
    finally
        close(surface)
    end
    raw = SceneEffect(;vulkan_glsl="uint user_effect(uint c,uint i,uint x,uint y,uint a,uint b,uint d,uint e) { return c; }")
    @test_throws r"no CPU implementation" make_surface(backend,(32,24);effect=raw)
    @test_throws r"fallback=:error" SceneEffect(;cpu=(args...)->UInt32(0),fallback=:cpu)
    @test_throws ArgumentError macroexpand(@__MODULE__,:(@scene_effect function bad(c::UInt32,id::UInt32,x::UInt32,y::UInt32,p0::UInt32,p1::UInt32,p2::UInt32,p3::UInt32)::UInt32
        return sin(c)
    end))
end

@testset "CPU effect errors keep the published generation" begin
    scene = effect_fixture(); backend = SceneCPU()
    effect = SceneEffect(;cpu=(c,id,x,y,p0,p1,p2,p3)->iszero(p0) ? c : error("effect failed"))
    surface = make_surface(backend,(32,24);effect)
    try
        prior = wait(submit!(backend,surface,scene))
        pixels = detached_image(prior).pixels.bytes
        set_effect_params!(surface,(1,0,0,0))
        bad = submit!(backend,surface,scene)
        @test_throws "effect failed" wait(bad)
        @test detached_image(prior).pixels.bytes == pixels
        set_effect_params!(surface,(0,0,0,0))
        @test detached_image(wait(submit!(backend,surface,scene))).pixels.bytes==pixels
    finally
        close(surface)
    end
end

# Julia identifiers need not be valid GLSL identifiers. This effect also uses
# defined UInt32 overflow and the endpoint shift counts 0 and 31.
const SCENE_EDGE_EFFECT = @scene_effect function boundary_effect(buffer::UInt32,sample::UInt32,σ::UInt32,y::UInt32,p0::UInt32,p1::UInt32,p2::UInt32,p3::UInt32)::UInt32
    λόγος::UInt32 = buffer+p0
    if (sample & UInt32(1)) == UInt32(1)
        return (buffer & UInt32(16776960)) | (λόγος >> 31) | ((p1 << 31) >> 31)
    else
        return (buffer & UInt32(16776960)) | (σ >> 0)
    end
end

@testset "Effect types, control flow and identifier hygiene" begin
    @test !occursin("buffer",SCENE_EDGE_EFFECT.vulkan_glsl)
    @test !occursin("sample",SCENE_EDGE_EFFECT.vulkan_glsl)
    @test !occursin("λόγος",SCENE_EDGE_EFFECT.vulkan_glsl)
    @test SCENE_EDGE_EFFECT.cpu(typemax(UInt32),UInt32(1),UInt32(3),UInt32(0),UInt32(1),UInt32(1),UInt32(0),UInt32(0)) == UInt32(0x00ffff01)
    function expand_body(body)
        macroexpand(@__MODULE__,:(@scene_effect function invalid(c::UInt32,id::UInt32,x::UInt32,y::UInt32,p0::UInt32,p1::UInt32,p2::UInt32,p3::UInt32)::UInt32
            $body
        end))
    end
    @test_throws r"UInt32 expression" expand_body(:(return c==id))
    @test_throws r"conditions must be Boolean" expand_body(:(if c; return c; else; return id; end))
    @test_throws r"unsupported effect variable" expand_body(:(if c==id; temp::UInt32 = c; end; return temp))
    @test_throws r"every scene effect path" expand_body(:(if c==id; return c; end))
    @test_throws r"unique across branches" expand_body(:(if c==id; temp::UInt32 = c; return temp; else; temp::UInt32 = id; return temp; end))
    @test_throws r"unsupported scene effect operation" expand_body(:(return c >> 32))
    @test_throws r"unsupported scene effect operation" expand_body(:(return c >> p0))
    @test_throws r"unsupported scene effect operation" expand_body(:(return c ÷ p0))
    @test_throws r"UInt32.*constants" expand_body(:(return c+1))
end

module ShadowedEffectIntrinsics
using VellumScene3D: @scene_effect
min(a,b) = max(a,b)
effect_red(x) = UInt32(99)
const paint = @scene_effect function shadowed(color::UInt32,id::UInt32,x::UInt32,y::UInt32,p0::UInt32,p1::UInt32,p2::UInt32,p3::UInt32)::UInt32
    return min(effect_red(color),p0)
end
# The descriptive function name is not a public method whose body can be replaced.
shadowed(args...) = UInt32(200)
end

const SCENE_BRANCH_EFFECT = @scene_effect function branch_effect(c::UInt32,id::UInt32,x::UInt32,y::UInt32,p0::UInt32,p1::UInt32,p2::UInt32,p3::UInt32)::UInt32
    if p0==p1
        return c
    elseif p0==x
        return p0
    else
        return p1
    end
end

@testset "Portable effects use private canonical intrinsics" begin
    @test ShadowedEffectIntrinsics.paint.cpu(UInt32(0x12),UInt32(7),UInt32(0),UInt32(0),UInt32(7),UInt32(0),UInt32(0),UInt32(0)) == UInt32(7)
    @test SCENE_BRANCH_EFFECT.cpu(ntuple(_->UInt32(0),8)...) == UInt32(0)
    @test SCENE_BRANCH_EFFECT.cpu(UInt32(5),UInt32(1),UInt32(2),UInt32(0),UInt32(2),UInt32(3),UInt32(0),UInt32(0)) == UInt32(2)
end

@testset "CPU effect callbacks cannot mutate the rendering target" begin
    scene = effect_fixture(); backend = SceneCPU()
    action = Ref{Function}(() -> nothing)
    effect = SceneEffect(;cpu=(c,id,x,y,p0,p1,p2,p3)->begin
        iszero(p0) || action[]()
        c
    end)
    surface = make_surface(backend,(32,24);effect)
    try
        prior = wait(submit!(backend,surface,scene))
        pixels = detached_image(prior).pixels.bytes
        set_effect_params!(surface,(1,0,0,0))
        current = Ref{Any}()
        for f in (() -> cancel!(current[]), () -> close(surface), () -> wait(current[]),
                  () -> submit!(backend,surface,scene), () -> set_effect_params!(surface,(0,0,0,0)))
            action[] = f
            current[] = submit!(backend,surface,scene)
            @test_throws ModelError wait(current[])
            @test !completed(current[])
            @test detached_image(prior).pixels.bytes==pixels
        end
        set_effect_params!(surface,(0,0,0,0))
        @test detached_image(wait(submit!(backend,surface,scene))).pixels.bytes==pixels
    finally
        close(surface)
    end
end
