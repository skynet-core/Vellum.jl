# Run the Julia source and its generated, import-free module under Wasmtime.
using Test, Libdl, Vellum
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","fractal_clock_kernel.jl"))
const K = FractalClockKernel
const wasm = length(ARGS)==0 ? joinpath(@__DIR__,"..","..","packages","VellumUI","assets","wasm","fractal-clock.wasm") : only(ARGS)
bytes=read(wasm)
@testset "Julia Fractal Clock" begin
    memory=zeros(UInt8,14_000_000)
    hashes=Int32[]
    function mesh_hash(p)
        words=Int(K.i32(p,K.USED))
        data=unsafe_wrap(Vector{UInt32},Ptr{UInt32}(p+Int(K.MESH)),words)
        h=UInt32(2166136261)
        for value in data
            h=(h ⊻ value)*UInt32(16777619)
        end
        return reinterpret(Int32,h)
    end
    GC.@preserve memory begin
        p=pointer(memory)
        @test K.clock_generate(p,72769.25,2f0,30f0,1276f0,735f0,.25f0,2.5f0,Int32(9),.8f0,.8f0,.9f0)==2023
        push!(hashes,mesh_hash(p))
        @test K.clock_generate(p,72769.25,2f0,30f0,1276f0,735f0,.73f0,5f0,Int32(13),.8f0,.93f0,.86f0)==13266
        push!(hashes,mesh_hash(p))
        @test K.clock_generate(p,72769.25,2f0,30f0,1276f0,735f0,0f0,5f0,Int32(13),.8f0,.93f0,.86f0)==0
        K.clock_tick(p,72769.25);K.clock_set(p,Int32(6),1.0);K.clock_tick(p,100.0)
        @test K.clock_time(p)==72769.25
        K.clock_drag(p,Int32(0),20.0);K.clock_drag(p,Int32(1),60.0)
        @test K.clock_get(p,Int32(8)) ≈ 0.4
        K.clock_drag(p,Int32(3),60.0);@test K.clock_get(p,Int32(8))==0
    end
    Libdl.dlopen(Vellum._wasmtime_library()) do lib
        engine=ccall(Libdl.dlsym(lib,:wasm_engine_new),Ptr{Cvoid},())
        mod=Ref{Ptr{Cvoid}}(C_NULL); imports=Ref(Vellum._WasmBytes(0,C_NULL))
        try
            err=ccall(Libdl.dlsym(lib,:wasmtime_module_new),Ptr{Cvoid},(Ptr{Cvoid},Ptr{UInt8},Csize_t,Ref{Ptr{Cvoid}}),engine,bytes,length(bytes),mod)
            @test err==C_NULL
            err==C_NULL || error("Wasmtime rejected Julia clock module")
            ccall(Libdl.dlsym(lib,:wasmtime_module_imports),Cvoid,(Ptr{Cvoid},Ref{Vellum._WasmBytes}),mod[],imports)
            @test imports[].size==0
        finally
            ccall(Libdl.dlsym(lib,:wasm_importtype_vec_delete),Cvoid,(Ref{Vellum._WasmBytes},),imports)
            mod[]==C_NULL || ccall(Libdl.dlsym(lib,:wasmtime_module_delete),Cvoid,(Ptr{Cvoid},),mod[])
            ccall(Libdl.dlsym(lib,:wasm_engine_delete),Cvoid,(Ptr{Cvoid},),engine)
        end
    end
    binary=join(string(Char(0x5c),string(b;base=16,pad=2)) for b in bytes)
    spec="(module \$clock binary \""*binary*"\")\n"*raw"""
    (register "clock" $clock)
    (module $reader
      (import "clock" "memory" (memory 256 256))
      (func (export "hash") (result i32)
        (local $i i32) (local $count i32) (local $h i32)
        (local.set $count (i32.load (i32.const 262452)))
        (local.set $h (i32.const -2128831035))
        (block $done (loop $next
          (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
          (local.set $h (i32.mul (i32.xor (local.get $h) (i32.load (i32.add (i32.const 1310720) (i32.mul (local.get $i) (i32.const 4))))) (i32.const 16777619)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $next)))
        (local.get $h)))
    """*raw"""
    (assert_return (invoke $clock "generate" (f64.const 72769.25) (f32.const 2) (f32.const 30) (f32.const 1276) (f32.const 735) (f32.const 0.25) (f32.const 2.5) (i32.const 9) (f32.const 0.8) (f32.const 0.8) (f32.const 0.9)) (i32.const 2023))
    """*"(assert_return (invoke \$reader \"hash\") (i32.const $(hashes[1])))\n"*raw"""
    (assert_return (invoke $clock "generate" (f64.const 72769.25) (f32.const 2) (f32.const 30) (f32.const 1276) (f32.const 735) (f32.const 0.73) (f32.const 5) (i32.const 13) (f32.const 0.8) (f32.const 0.93) (f32.const 0.86)) (i32.const 13266))
    """*"(assert_return (invoke \$reader \"hash\") (i32.const $(hashes[2])))\n"*raw"""
    (assert_return (invoke $clock "generate" (f64.const 72769.25) (f32.const 2) (f32.const 30) (f32.const 1276) (f32.const 735) (f32.const 0) (f32.const 5) (i32.const 13) (f32.const 0.8) (f32.const 0.93) (f32.const 0.86)) (i32.const 0))
    (invoke $clock "tick" (f64.const 72769.25))
    (invoke $clock "set" (i32.const 6) (f64.const 1))
    (invoke $clock "tick" (f64.const 100))
    (assert_return (invoke $clock "time") (f64.const 72769.25))
    (invoke $clock "drag" (i32.const 0) (f64.const 20))
    (invoke $clock "drag" (i32.const 1) (f64.const 60))
    (assert_return (invoke $clock "get" (i32.const 8)) (f64.const 0.4))
    (invoke $clock "drag" (i32.const 3) (f64.const 60))
    (assert_return (invoke $clock "get" (i32.const 8)) (f64.const 0))
    (invoke $clock "reset")
    (assert_return (invoke $clock "get" (i32.const 0)) (f64.const 0.25))
    (assert_return (invoke $clock "get" (i32.const 2)) (f64.const 9))
    (assert_return (invoke $clock "get" (i32.const 6)) (f64.const 0))
    (assert_return (invoke $clock "mesh_ptr") (i32.const 1310720))
    """
    mktempdir() do dir
        path=joinpath(dir,"clock.wast");write(path,spec)
        runtime=get(()->Vellum.Wasmtime_jll.wasmtime(),ENV,"VELLUM_WASMTIME_CLI")
        @test success(run(ignorestatus(addenv(`$runtime wast $path`,"XDG_CACHE_HOME"=>dir))))
    end
end
