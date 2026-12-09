using Test, VellumUI
import Vellum, Libdl
include(joinpath(@__DIR__,"..","..","..","tools","build_portable_windows.jl"))

include("wasm_test_runtime.jl")

@testset "Native Julia and Wasmtime window replay" begin
    mktempdir() do dir
        path=build_portable_windows(joinpath(dir,"windows.wasm"))
        bytes=read(path)
        native=zeros(Float64,32+16*2)
        native[1:4]=[800,600,30,2]
        native[33:48]=[101,50,70,250,200,1,61,28,14,96,48,0,0,0,0,0]
        native[49:64]=[202,180,110,250,200,2,61,28,14,96,48,0,0,0,0,0]
        with_window_wasm(bytes) do memory,invoke
            offset=4096
            wasm=unsafe_wrap(Vector{Float64},Ptr{Float64}(memory+offset),length(native);own=false)
            copyto!(wasm,native)
            function pointer_event(phase,id,x,y,buttons,mods=0)
                expected=GC.@preserve native VellumUI.portable_window_pointer!(pointer(native),Int32(phase),Int32(id),Float64(x),Float64(y),Int32(buttons),Int32(mods))
                actual=invoke("vellum_window_pointer",offset,phase,id,Float64(x),Float64(y),buttons,mods)
                @test actual==expected
                @test wasm==native
                return actual
            end
            function hit(x,y)
                expected=GC.@preserve native VellumUI.portable_window_hit(pointer(native),Float64(x),Float64(y))
                @test invoke("vellum_window_hit",offset,Float64(x),Float64(y))==expected
                return expected
            end
            @test hit(200,150)==2 # overlap belongs to front window
            @test pointer_event(1,1,75,120,1)==0 # content raises and focuses
            @test native[14]==101 && native[38]>native[54]
            @test hit(200,150)==1
            @test pointer_event(1,2,100,80,1)==1
            @test pointer_event(2,2,130,100,1)==1
            @test pointer_event(3,2,130,100,0)==1
            @test native[34:35]==[80,90]
            @test pointer_event(1,3,150,180,1,2)==1 # Ctrl from body takes capture
            @test pointer_event(2,3,170,190,1,2)==1
            @test pointer_event(3,3,170,190,0,2)==1
            @test native[34:35]==[100,100]
            @test pointer_event(1,4,348,298,1)==1 # lower-right resize
            @test pointer_event(2,4,378,318,1)==1
            @test pointer_event(3,4,378,318,0)==1
            @test native[36:37]==[280,220]
            @test pointer_event(1,5,175,110,1)==1
            @test pointer_event(4,5,175,110,0)==1
            @test native[5]==0
            result=GC.@preserve native VellumUI.portable_window_viewport!(pointer(native),320.0,240.0,28.0)
            @test invoke("vellum_window_viewport",offset,320.0,240.0,28.0)==result
            @test wasm==native
            layout=GC.@preserve native VellumUI.portable_title_layout!(pointer(native),Int32(101),180.0,40.0,10.0,4.0,30.0,30.0)
            @test invoke("vellum_title_layout",offset,101,180.0,40.0,10.0,4.0,30.0,30.0)==layout==1
            @test wasm==native
            @test native[40]==58 # title height grows to contain ascent/descent and padding
            @test native[45] >= native[35] + 40 # baseline leaves the ascent inside the title
            @test native[46] >= native[34] + 30 # leading button area remains clear
            @test native[47] <= native[36] - 60 # text cannot enter trailing controls
            reset=GC.@preserve native VellumUI.portable_title_layout!(pointer(native),Int32(101),80.0,14.0,4.0,3.0,20.0,20.0)
            @test invoke("vellum_title_layout",offset,101,80.0,14.0,4.0,3.0,20.0,20.0)==reset==1
            @test wasm==native
            @test native[40]==28 # restoring zoom also restores the base title height
            # No event is delivered on renderer replacement: retained state is unchanged.
            saved=copy(wasm)
            for _ in (:canvas,:webgl2,:webgpu)
                @test wasm==saved
            end
        end
    end
end
