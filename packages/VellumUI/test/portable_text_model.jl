using Test
include(joinpath(@__DIR__,"..","src","portable_text_model.jl"))

@testset "portable UTF-16 editing and composition" begin
    storage=zeros(UInt8,portable_text_bytes(128)); p=pointer(storage)
    function insert(start,stop,s)
        input=transcode(UInt16,s)
        GC.@preserve input portable_text_replace!(p,Int32(start),Int32(stop),pointer(input),Int32(length(input)))
    end
    function update(s)
        input=transcode(UInt16,s)
        GC.@preserve input portable_text_composition_update!(p,pointer(input),Int32(length(input)))
    end
    function textvalue()
        n=pt_i(p,Int32(1)); String(transcode(UInt8,unsafe_wrap(Vector{UInt16},pt_buffer(p,Int32(0)),Int(n))))
    end
    GC.@preserve storage begin
        @test portable_text_init!(p,Int32(128),Int32(0))==1
        @test insert(0,0,"A😀e\u0301") == 1
        @test textvalue()=="A😀e\u0301"
        @test portable_text_select!(p,Int32(1),Int32(3))==1
        @test portable_text_composition_begin!(p)==1
        @test update("候")==1
        @test update("候補")==1
        @test textvalue()=="A候補e\u0301"
        @test portable_text_composition_end!(p,Int32(1))==1
        @test portable_text_history!(p,Int32(1))==1
        @test textvalue()=="A😀e\u0301"
        @test (pt_i(p,Int32(2)),pt_i(p,Int32(3)))==(1,3)
        @test portable_text_history!(p,Int32(0))==1
        @test textvalue()=="A候補e\u0301"
        @test portable_text_composition_begin!(p)==1
        @test update("仮")==1
        @test portable_text_composition_end!(p,Int32(0))==1
        @test textvalue()=="A候補e\u0301"
        @test insert(0,0,"x"^200)==0
        @test textvalue()=="A候補e\u0301"
        @test portable_text_select!(p,Int32(-1),Int32(0))==0
        @test portable_text_init!(p,Int32(128),Int32(0))==1
        for i in 1:70
            @test insert(i-1,i-1,string(i%10))==1
        end
        @test textvalue()==repeat("1234567890",7)
        for _ in 1:64; @test portable_text_history!(p,Int32(1))==1; end
        @test textvalue()=="123456"
        @test portable_text_history!(p,Int32(1))==0
        for _ in 1:64; @test portable_text_history!(p,Int32(0))==1; end
        @test textvalue()==repeat("1234567890",7)
        @test portable_text_history!(p,Int32(0))==0
    end
end

@testset "portable text history 4 MiB budget" begin
    capacity=Int32(70_000);storage=zeros(UInt8,portable_text_bytes(capacity));p=pointer(storage)
    source=fill(UInt16('a'),Int(capacity))
    GC.@preserve storage source begin
        @test portable_text_init!(p,capacity,Int32(0))==1
        @test portable_text_replace!(p,Int32(0),Int32(0),pointer(source),capacity)==1
        for i in 1:65
            source[end]=UInt16('a'+(i%20))
            @test portable_text_replace!(p,Int32(0),capacity,pointer(source),capacity)==1
        end
        @test pt_i(p,Int32(7))==59
        @test pt_i(p,Int32(14))==59*70_000
        for _ in 1:59; @test portable_text_history!(p,Int32(1))==1;end
        @test portable_text_history!(p,Int32(1))==0
    end
end
