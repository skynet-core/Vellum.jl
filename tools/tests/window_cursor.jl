using Test
module Windows
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_windows.jl"))
end
const W=Windows
@testset "Window resize hit and cursor parity" begin
    data=zeros(Float64,32+16*2);data[1:4]=[800.,600.,0.,1.]
    GC.@preserve data begin
        p=pointer(data);b=W.pw_base(Int32(1));W.pw_store!(p,b+1,1);W.pw_store!(p,b+2,100);W.pw_store!(p,b+3,100)
        W.pw_store!(p,b+4,200);W.pw_store!(p,b+5,160);W.pw_store!(p,b+6,1);W.pw_store!(p,b+7,61)
        W.pw_store!(p,b+8,30);W.pw_store!(p,b+9,14);W.pw_store!(p,b+10,80);W.pw_store!(p,b+11,50)
        cases=((102.,102.,4,3),(200.,102.,5,2),(298.,102.,6,4),(102.,150.,7,1),
               (298.,150.,8,1),(102.,258.,9,4),(200.,258.,10,2),(298.,258.,11,3))
        for (x,y,part,cursor) in cases
            @test W.portable_window_hit(p,x,y)==1
            @test W.portable_window_part(p,Int32(1),x,y)==part
            @test W.portable_window_cursor(Int32(part))==cursor
        end
        for (x,y,part,_) in cases
            W.pw_store!(p,b+2,100);W.pw_store!(p,b+3,100);W.pw_store!(p,b+4,200);W.pw_store!(p,b+5,160)
            west=part in (4,7,9);east=part in (6,8,11);north=part in (4,5,6);south=part in (9,10,11)
            dx=west ? -12.0 : east ? 12.0 : 0.0;dy=north ? -10.0 : south ? 10.0 : 0.0
            @test W.portable_window_pointer!(p,Int32(1),Int32(7),x,y,Int32(1),Int32(0))==1
            @test W.portable_window_pointer!(p,Int32(2),Int32(7),x+dx,y+dy,Int32(1),Int32(0))==1
            @test W.pw_load(p,b+2)==(west ? 88 : 100) && W.pw_load(p,b+3)==(north ? 90 : 100)
            @test W.pw_load(p,b+4)==(west || east ? 212 : 200) && W.pw_load(p,b+5)==(north || south ? 170 : 160)
            W.portable_window_pointer!(p,Int32(4),Int32(7),x+dx,y+dy,Int32(0),Int32(0))
        end
        W.pw_store!(p,b+2,100);W.pw_store!(p,b+3,100);W.pw_store!(p,b+4,200);W.pw_store!(p,b+5,160)
        @test W.portable_window_part(p,Int32(1),102.,120.)==7
        @test W.portable_window_part(p,Int32(1),298.,120.)==8
        @test W.portable_window_pointer!(p,Int32(1),Int32(1),102.,150.,Int32(1),Int32(0))==1
        @test W.portable_window_pointer!(p,Int32(2),Int32(1),82.,150.,Int32(1),Int32(0))==1
        @test W.pw_load(p,b+2)==80 && W.pw_load(p,b+4)==220
        W.portable_window_pointer!(p,Int32(4),Int32(1),82.,150.,Int32(0),Int32(0))
        W.pw_store!(p,21,22);W.pw_store!(p,22,10)
        @test W.portable_window_part(p,Int32(1),88.,150.)==7
        @test W.portable_window_part(p,Int32(1),85.,245.)==9
        W.pw_store!(p,21,0);W.pw_store!(p,22,0)
        W.pw_store!(p,b+7,45) # nonresizable
        @test W.portable_window_cursor(W.portable_window_part(p,Int32(1),82.,150.))==0
        W.pw_store!(p,b+7,63) # collapsed
        @test W.portable_window_cursor(W.portable_window_part(p,Int32(1),82.,102.))==0
        W.pw_store!(p,b+7,61);W.pw_store!(p,4,2);c=W.pw_base(Int32(2))
        for slot in 1:11;W.pw_store!(p,c+slot,W.pw_load(p,b+slot));end
        W.pw_store!(p,c+1,2);W.pw_store!(p,c+6,2);W.pw_store!(p,c+7,45)
        @test W.portable_window_hit(p,82.,150.)==2
        @test W.portable_window_cursor(W.portable_window_part(p,Int32(2),82.,150.))==0
    end
end
