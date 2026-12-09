# Differential execution of the Julia reference and its Wasm export. Optionally
# pass a legacy module path as the first argument for migration parity.
using Test, Libdl, Random, Vellum
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","interaction_store_kernel.jl"))
const K=InteractionStoreKernel
const wasm=joinpath(@__DIR__,"..","..","packages","VellumUI","assets","wasm","interaction-store.wasm")
const library=Libdl.dlopen(Vellum._wasmtime_library())
const sym(n)=Libdl.dlsym(library,n)
mutable struct Instance
    engine::Ptr{Cvoid}; store::Ptr{Cvoid}; context::Ptr{Cvoid}; mod::Ptr{Cvoid}; instance::Vector{UInt64}
end
function instance(bytes)
    engine=ccall(sym(:wasm_engine_new),Ptr{Cvoid},())
    store=ccall(sym(:wasmtime_store_new),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid}),engine,C_NULL,C_NULL)
    context=ccall(sym(:wasmtime_store_context),Ptr{Cvoid},(Ptr{Cvoid},),store)
    mod=Ref{Ptr{Cvoid}}(C_NULL)
    err=ccall(sym(:wasmtime_module_new),Ptr{Cvoid},(Ptr{Cvoid},Ptr{UInt8},Csize_t,Ref{Ptr{Cvoid}}),engine,bytes,length(bytes),mod)
    err==C_NULL || error("module compilation failed")
    imports=Ref(Vellum._WasmBytes(0,C_NULL))
    ccall(sym(:wasmtime_module_imports),Cvoid,(Ptr{Cvoid},Ref{Vellum._WasmBytes}),mod[],imports)
    @test imports[].size==0
    ccall(sym(:wasm_importtype_vec_delete),Cvoid,(Ref{Vellum._WasmBytes},),imports)
    inst=zeros(UInt64,2);trap=Ref{Ptr{Cvoid}}(C_NULL)
    err=ccall(sym(:wasmtime_instance_new),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Csize_t,Ptr{UInt64},Ref{Ptr{Cvoid}}),context,mod[],C_NULL,0,inst,trap)
    err==C_NULL && trap[]==C_NULL || error("instantiation failed")
    Instance(engine,store,context,mod[],inst)
end
function call(i::Instance,name::Symbol,args...; float=false,void=false)
    ext=zeros(UInt64,8); n=String(name)
    found=ccall(sym(:wasmtime_instance_export_get),Bool,(Ptr{Cvoid},Ptr{UInt64},Cstring,Csize_t,Ptr{UInt64}),i.context,i.instance,n,ncodeunits(n),ext)
    found || error("missing export $name")
    values=zeros(UInt64,2*max(1,length(args)))
    for (j,a) in enumerate(args)
        values[2j-1]=a isa Float64 ? reinterpret(UInt64,a) : UInt64(reinterpret(UInt32,Int32(a)))
    end
    trap=Ref{Ptr{Cvoid}}(C_NULL)
    GC.@preserve ext begin
        err=ccall(sym(:wasmtime_func_call_unchecked),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid},Ptr{UInt64},Csize_t,Ref{Ptr{Cvoid}}),i.context,Ptr{Cvoid}(pointer(ext)+8),values,max(1,length(args)),trap)
        err==C_NULL && trap[]==C_NULL || error("call failed: $name")
    end
    void ? nothing : float ? reinterpret(Float64,values[1]) : reinterpret(Int32,UInt32(values[1]&0xffffffff))
end
function close(i::Instance)
    ccall(sym(:wasmtime_module_delete),Cvoid,(Ptr{Cvoid},),i.mod)
    ccall(sym(:wasmtime_store_delete),Cvoid,(Ptr{Cvoid},),i.store)
    ccall(sym(:wasm_engine_delete),Cvoid,(Ptr{Cvoid},),i.engine)
end
@testset "interaction Julia and Wasm parity" begin
    instances=[instance(read(wasm))]
    isempty(ARGS) || push!(instances,instance(read(only(ARGS))))
    memory=zeros(UInt8,350_000)
    GC.@preserve memory begin
        p=pointer(memory)
        function check(name,args...;float=false,void=false)
            expected=getfield(K,name)(p,args...)
            for i in instances
                @test isequal(call(i,name,args...;float,void),expected)
            end
            expected
        end
        check(:frame_begin)
        check(:window_put,Int32(1),Int32(-5),0.,0.,100.,100.,Int32(1))
        check(:window_put,Int32(2),Int32(-2),0.,0.,100.,100.,Int32(1))
        check(:control_put,Int32(2),Int32(11),Int32(-8),0.,0.,50.,50.,Int32(1),Int32(1))
        check(:control_put,Int32(2),Int32(12),Int32(-3),0.,0.,50.,50.,Int32(1),Int32(1))
        @test check(:hit,5.,5.)==12
        @test check(:hit_window)==2
        check(:focus_move,Int32(2),Int32(1));check(:focus_control)
        check(:key,Int32(1),Int32(32),Int32(0));check(:key,Int32(1),Int32(32),Int32(0))
        check(:get_i32,Int32(2),Int32(11),Int32(0))
        check(:key,Int32(2),Int32(32),Int32(0))
        check(:pointer,Int32(1),Int32(4),5.,5.,Int32(1),Int32(7))
        check(:pointer,Int32(3),Int32(9),5.,5.,Int32(0),Int32(0))
        check(:pointer,Int32(3),Int32(4),5.,5.,Int32(0),Int32(0))
        check(:get_i32,Int32(2),Int32(12),Int32(0))
        for j in 0:7;check(:event_i32,Int32(j));end
        check(:event_f64,Int32(0);float=true);check(:event_f64,Int32(1);float=true)
        check(:set_f64,Int32(2),Int32(12),Int32(3),2.75);check(:get_f64,Int32(2),Int32(12),Int32(3);float=true)
        check(:set_i32,Int32(2),Int32(12),Int32(-1),Int32(5))
        check(:pointer,Int32(1),Int32(3),5.,5.,Int32(1),Int32(0))
        check(:control_forget,Int32(2),Int32(12));check(:pointer,Int32(3),Int32(3),5.,5.,Int32(0),Int32(0))
        check(:focus_window);check(:focus_control);check(:window_forget,Int32(2))
        check(:frame_end;void=true);check(:frame_begin);check(:hit,5.,5.)
        check(:window_put,Int32(3),Int32(0),0.,0.,10.,10.,Int32(1))
        check(:control_put,Int32(3),Int32(8),Int32(0),0.,0.,10.,10.,Int32(1),Int32(1))
        check(:get_i32,Int32(3),Int32(8),Int32(0))
        # Exercise free-slot reuse, equal signed z, stale epochs and capture over
        # a reproducible mixed sequence, including independent window records.
        rng=MersenneTwister(2741)
        for step in 1:250
            w=Int32(rand(rng,1:5)); c=Int32(rand(rng,1:12)); z=Int32(rand(rng,-4:4))
            action=rand(rng,1:9)
            if action==1
                check(:frame_begin)
            elseif action==2
                check(:window_put,w,z,0.,0.,100.,100.,Int32(1))
            elseif action==3
                check(:control_put,w,c,z,0.,0.,40.,40.,Int32(1),Int32(1))
            elseif action==4
                check(:control_forget,w,c)
            elseif action==5
                check(:window_forget,w)
            elseif action==6
                check(:focus_move,w,Int32(rand(rng,Bool) ? 1 : -1))
            elseif action==7
                check(:pointer,Int32(rand(rng,1:4)),Int32(rand(rng,1:3)),5.,5.,Int32(1),Int32(0))
            elseif action==8
                check(:set_i32,w,c,Int32(0),z)
            else
                check(:hit,5.,5.);check(:hit_window)
            end
        end
    end
    foreach(close,instances)
end
