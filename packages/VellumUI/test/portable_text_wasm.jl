using Test, VellumUI
import Vellum, Libdl
include(joinpath(@__DIR__,"..","..","..","tools","build_portable_text.jl"))
include("wasm_test_runtime.jl")
@testset "Julia and Wasmtime UTF-16 text replay" begin
    mktempdir() do dir
        bytes=read(build_portable_text(joinpath(dir,"text.wasm")))
        native=zeros(UInt8,portable_text_bytes(128)); offset=4096; inputoffset=50000
        with_window_wasm(bytes) do memory,invoke
            wasm=unsafe_wrap(Vector{UInt8},memory+offset,length(native);own=false)
            function check(name,fn,args...)
                expected=GC.@preserve native fn(pointer(native),Int32.(args)...)
                actual=invoke(name,offset,args...)
                @test actual==expected
                @test wasm==native
            end
            function replacement(a,b,s;composition=false)
                input=transcode(UInt16,s); count=length(input)
                unsafe_copyto!(Ptr{UInt16}(memory+inputoffset),pointer(input),count)
                expected=GC.@preserve native input begin
                    if composition
                        portable_text_composition_update!(pointer(native),pointer(input),Int32(count))
                    else
                        portable_text_replace!(pointer(native),Int32(a),Int32(b),pointer(input),Int32(count))
                    end
                end
                actual=composition ? invoke("text_composition_update",offset,inputoffset,count) : invoke("text_replace",offset,a,b,inputoffset,count)
                @test actual==expected
                @test wasm==native
            end
            check("text_init",portable_text_init!,128,0)
            replacement(0,0,"A😀e\u0301")
            check("text_select",portable_text_select!,1,3)
            check("text_composition_begin",portable_text_composition_begin!)
            replacement(0,0,"候";composition=true)
            replacement(0,0,"候補";composition=true)
            check("text_composition_end",portable_text_composition_end!,1)
            check("text_history",portable_text_history!,1)
            check("text_history",portable_text_history!,0)
            check("text_composition_begin",portable_text_composition_begin!)
            replacement(0,0,"仮";composition=true)
            check("text_composition_end",portable_text_composition_end!,0)
            replacement(0,0,"x"^200)
            check("text_select",portable_text_select!,-1,0)
            check("text_init",portable_text_init!,128,0)
            for i in 1:70; replacement(i-1,i-1,string(i%10)); end
            for _ in 1:64; check("text_history",portable_text_history!,1); end
            check("text_history",portable_text_history!,1)
            for _ in 1:64; check("text_history",portable_text_history!,0); end
            check("text_history",portable_text_history!,0)
        end
    end
end
