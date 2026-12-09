# Native Julia and Wasmtime execute the same painting/string geometry source.
using Test, Libdl, Vellum
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","fractal_clock_kernel.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","paint_geometry_kernel.jl"))
const K=FractalClockKernel;const P=PaintGeometryKernel
const wasm=length(ARGS)==0 ? joinpath(@__DIR__,"..","..","packages","VellumUI","assets","wasm","paint-geometry.wasm") : only(ARGS)
bytes=read(wasm)
@testset "Paint camera navigation" begin
    data=zeros(UInt8,Int(PaintGeometryKernel.WORKSPACE_SIZE))
    GC.@preserve data begin
        p=pointer(data); P=PaintGeometryKernel; K=FractalClockKernel
        P.paint_render(p,20f0,30f0,400f0,300f0)
        anchor=P.unproject(p,165f0,175f0)
        P.paint_wheel(p,-500.0,165f0,175f0)
        @test K.f32(p,P.ZOOM) ≈ 1.5f0
        @test all(isapprox.(P.unproject(p,165f0,175f0),anchor;atol=1f-5))
        center=(K.f32(p,P.CENTERX),K.f32(p,P.CENTERY),K.f32(p,P.CENTERZ))
        P.paint_pointer(p,Int32(0),180f0,140f0,Int32(1))
        P.paint_pointer(p,Int32(1),230f0,160f0)
        @test P.paint_get(p,Int32(1)) == 0
        P.paint_pointer(p,Int32(3),230f0,160f0)
        @test (K.f32(p,P.CENTERX),K.f32(p,P.CENTERY),K.f32(p,P.CENTERZ)) == center
        P.paint_pointer(p,Int32(0),180f0,140f0,Int32(1))
        P.paint_pointer(p,Int32(2),230f0,160f0)
        center=(K.f32(p,P.CENTERX),K.f32(p,P.CENTERY),K.f32(p,P.CENTERZ))
        P.paint_set(p,Int32(0),1.0)
        P.paint_pointer(p,Int32(0),100f0,100f0)
        P.paint_pointer(p,Int32(2),140f0,120f0)
        @test P.unproject(p,220f0,180f0) == center
        P.paint_set(p,Int32(0),0.0)
        P.paint_pointer(p,Int32(0),165f0,175f0)
        at=P.POINTS
        xx,yy,zz=P.camera_point(K.f32(p,at)-center[1],K.f32(p,at+Int32(4))-center[2],K.f32(p,at+Int32(8))-center[3],K.sine(K.f32(p,P.YAW)),K.cosine(K.f32(p,P.YAW)),K.sine(K.f32(p,P.PITCH)),K.cosine(K.f32(p,P.PITCH)))
        sx,sy=P.screen_point(xx*K.f32(p,P.ZOOM),yy*K.f32(p,P.ZOOM),zz,20f0,30f0,400f0,300f0)
        @test sx ≈ 165f0 atol=0.01
        @test sy ≈ 175f0 atol=0.01
        P.paint_pointer(p,Int32(2),165f0,175f0)
        for _ in 1:100
            P.paint_wheel(p,1000.0,220f0,180f0)
        end
        @test K.f32(p,P.ZOOM) == 0.1f0
        P.paint_wheel(p,NaN,220f0,180f0)
        @test K.f32(p,P.ZOOM) == 0.1f0
    end
end

@testset "Continuous projected brush coverage" begin
    # GPU renderers blend each trapezoid, so a translucent stroke must cover
    # its interior once even at the joins between short pointer samples.
    function coverage(mesh, x, y)
        count(eachcol(mesh)) do trap
            left0, right0, left1, right1, top, bottom = trap
            top <= y < bottom || return false
            t = (y-top)/(bottom-top)
            return left0+t*(left1-left0) <= x < right0+t*(right1-right0)
        end
    end
    function render_mesh(p)
        P.paint_render(p,0f0,0f0,320f0,180f0)
        data = unsafe_wrap(Vector{Float32},Ptr{Float32}(p+Int(K.MESH)),Int(K.i32(p,K.USED)))
        return reshape(data,6,:)
    end
    function render_stroke(p, points)
        P.paint_clear(p)
        for (i,(x,y)) in enumerate(points)
            phase = i==1 ? 0 : i==length(points) ? 2 : 1
            P.paint_pointer(p,Int32(phase),Float32(x),Float32(y))
        end
        return render_mesh(p)
    end
    memory = zeros(UInt8,Int(P.WORKSPACE_SIZE))
    GC.@preserve memory begin
        p = pointer(memory)
        render_mesh(p)
        P.paint_set(p,Int32(2),17.0)
        P.paint_set(p,Int32(12),128.0)
        for sign in (-1,1)
            samples = [(60+2i,70+sign*fld(i,3)) for i in 0:60]
            mesh = render_stroke(p,samples)
            @test all(64:175) do x
                y = 70+sign*(x-60)/6
                all(dy -> coverage(mesh,x+0.37,y+dy+0.19)==1, -6:6)
            end
            @test all(x -> coverage(mesh,x+0.37,70+sign*(x-60)/6+11)==0, 64:175)
        end
        tap = render_stroke(p,[(123,82),(123,82)])
        @test all(((-5.4,3.2),(6.1,2.3),(-2.7,-6.2),(0.3,6.8))) do (dx,dy)
            coverage(tap,123+dx,82+dy)==1
        end
        @test coverage(tap,130.2,89.1)==0

        segment = render_stroke(p,[(65,42),(115,42)])
        @test coverage(segment,59.3,45.2)==1 && coverage(segment,120.7,38.8)==1
        P.paint_pointer(p,Int32(0),155f0,42f0)
        P.paint_pointer(p,Int32(2),190f0,42f0)
        separate = render_mesh(p)
        @test coverage(separate,135.3,42.2)==0

        for end_y in (70,74)
            turnaround = render_stroke(p,[(60,70),(140,70),(70,end_y)])
            # The brush reaches beyond the turning point once; only the return
            # path can paint over the incoming segment.
            @test all(((145.4,71.2),(146.2,67.7),(143.6,75.2))) do (x,y)
                coverage(turnaround,x,y)==1
            end
            @test coverage(turnaround,147.3,76.7)==0
        end

        corner = render_stroke(p,[(60,70),(140,70),(140,120)])
        @test coverage(corner,133.1,76.11)==1

        render_stroke(p,[(60,12),(170,12)])
        P.paint_pointer(p,Int32(0),110f0,90f0,Int32(1))
        P.paint_pointer(p,Int32(2),110f0,74f0)
        cropped = render_mesh(p)
        @test coverage(cropped,112.3,2.5)==1 && coverage(cropped,112.3,-0.5)==0
    end
end

@testset "Paint edit history" begin
    mem=zeros(UInt8,Int(PaintGeometryKernel.WORKSPACE_SIZE))
    GC.@preserve mem begin
        p=pointer(mem);P.paint_render(p,0f0,0f0,400f0,300f0)
        stroke(x)=begin
            P.paint_pointer(p,Int32(0),x,20f0);P.paint_pointer(p,Int32(1),x+10f0,30f0);P.paint_pointer(p,Int32(2),x+20f0,40f0)
        end
        stroke(20f0);stroke(60f0)
        P.paint_pointer(p,Int32(0),100f0,20f0)
        @test P.paint_history(p,Int32(1))==0 && P.paint_get(p,Int32(1))==7
        @test P.paint_history(p,Int32(-1))==1 && P.paint_get(p,Int32(1))==6
        P.paint_pointer(p,Int32(0),100f0,20f0,Int32(1));P.paint_pointer(p,Int32(1),120f0,20f0)
        center=K.f32(p,P.CENTERX)
        @test P.paint_history(p,Int32(-1))==0 && K.f32(p,P.CENTERX)==center
        P.paint_pointer(p,Int32(2),120f0,20f0)
        @test P.paint_get(p,Int32(1))==6
        @test P.paint_history(p,Int32(-1))==1 && P.paint_get(p,Int32(1))==3
        P.paint_pointer(p,Int32(0),100f0,20f0);P.paint_pointer(p,Int32(3),100f0,20f0)
        @test P.paint_history(p,Int32(1))==1 && P.paint_get(p,Int32(1))==6
        P.paint_clear(p)
        @test P.paint_history(p,Int32(-1))==1 && P.paint_get(p,Int32(1))==6
        @test P.paint_history(p,Int32(1))==1 && P.paint_get(p,Int32(1))==0
        P.paint_clear(p)
        @test P.paint_history(p,Int32(-1))==1 && P.paint_get(p,Int32(1))==6
        stroke(100f0)
        @test P.paint_history(p,Int32(1))==0
        # Fill to capacity, then exercise full Clear payload and ring eviction.
        K.i32!(p,P.COUNT,P.MAX_POINTS)
        P.paint_pointer(p,Int32(0),20f0,20f0);P.paint_pointer(p,Int32(2),30f0,30f0)
        P.paint_clear(p)
        @test P.paint_history(p,Int32(-1))==1 && P.paint_get(p,Int32(1))==P.MAX_POINTS
        @test P.paint_history(p,Int32(1))==1 && P.paint_get(p,Int32(1))==0
        for _ in 1:5
            K.i32!(p,P.COUNT,P.MAX_POINTS);P.paint_clear(p)
        end
        @test K.i32(p,P.HISTORY_USED)<=P.HISTORY_POINT_LIMIT
        @test P.paint_history(p,Int32(-1))==1 && P.paint_get(p,Int32(1))==P.MAX_POINTS
    end
end

@testset "Julia painting and dancing strings" begin
    mem=zeros(UInt8,Int(PaintGeometryKernel.WORKSPACE_SIZE));hashes=Int32[];rotated_count=Ref(Int32(0))
    function mesh_hash(p)
        data=unsafe_wrap(Vector{UInt32},Ptr{UInt32}(p+Int(K.MESH)),Int(K.i32(p,K.USED)))
        h=UInt32(2166136261)
        for word in data;h=(h ⊻ word)*UInt32(16777619);end
        return reinterpret(Int32,h)
    end
    GC.@preserve mem begin
        p=pointer(mem)
        @test P.strings_render(p,NaN,0f0,0f0,400f0,140f0,Int32(0))==0
        @test P.strings_render(p,1.25,0f0,0f0,400f0,140f0,Int32(0))==3
        @test P.batch_value(p,Int32(0),Int32(3))==240
        @test P.batch_value(p,Int32(0),Int32(4))==0
        push!(hashes,mesh_hash(p))
        P.strings_set_colored(p,Int32(1));@test P.strings_colored(p)==1
        @test P.strings_render(p,1.25,0f0,0f0,400f0,140f0,Int32(1))==120
        @test P.batch_value(p,Int32(0),Int32(3))==255
        @test P.batch_value(p,Int32(0),Int32(2))!=P.batch_value(p,Int32(20),Int32(2))
        @test mesh_hash(p)==hashes[1]
        P.paint_render(p,0f0,0f0,400f0,300f0)
        P.paint_set(p,Int32(2),7.0);P.paint_set(p,Int32(3),1193046.0)
        P.paint_pointer(p,Int32(0),150f0,150f0);P.paint_pointer(p,Int32(1),180f0,150f0);P.paint_pointer(p,Int32(2),200f0,160f0)
        for (i,(x,y)) in enumerate(((150f0,150f0),(180f0,150f0),(200f0,160f0)))
            at=P.POINTS+Int32(i-1)*P.POINT_STRIDE
            xx,yy=P.project(K.f32(p,at),K.f32(p,at+Int32(4)),K.f32(p,at+Int32(8)),K.f32(p,P.YAW),K.f32(p,P.PITCH),0f0,0f0,400f0,300f0)
            @test isapprox(xx,x;atol=0.01) && isapprox(yy,y;atol=0.01)
        end
        @test P.paint_get(p,Int32(1))==3
        @test P.paint_render(p,0f0,0f0,400f0,300f0)==1
        @test P.batch_value(p,Int32(0),Int32(2))==1193046
        push!(hashes,mesh_hash(p))
        P.paint_set(p,Int32(3),1122867.0)
        P.paint_pointer(p,Int32(0),200f0,170f0);P.paint_pointer(p,Int32(1),220f0,180f0);P.paint_pointer(p,Int32(2),240f0,190f0)
        @test P.paint_render(p,0f0,0f0,400f0,300f0)==2
        @test P.batch_value(p,Int32(0),Int32(2))==1193046
        @test P.batch_value(p,Int32(1),Int32(2))==1122867
        before=P.paint_get(p,Int32(1));P.paint_pointer(p,Int32(0),100f0,100f0);P.paint_pointer(p,Int32(1),110f0,100f0);P.paint_pointer(p,Int32(3),110f0,100f0)
        @test P.paint_get(p,Int32(1))==before
        P.paint_set(p,Int32(0),1.0);P.paint_pointer(p,Int32(0),100f0,100f0);P.paint_pointer(p,Int32(1),140f0,110f0);P.paint_pointer(p,Int32(2),140f0,110f0)
        @test P.paint_get(p,Int32(4))>0.35
        rotated_count[]=P.paint_render(p,0f0,0f0,400f0,300f0);push!(hashes,mesh_hash(p))
        # At an edge-on angle, new input still lies under the pointer while
        # earlier marks stay in world space and move with the camera.
        first=P.POINTS
        world=(K.f32(p,first),K.f32(p,first+Int32(4)),K.f32(p,first+Int32(8)))
        oldscreen=P.project(world...,K.f32(p,P.YAW),K.f32(p,P.PITCH),0f0,0f0,400f0,300f0)
        K.f32!(p,P.YAW,Float32(pi/2));K.f32!(p,P.PITCH,1.3f0)
        newscreen=P.project(world...,K.f32(p,P.YAW),K.f32(p,P.PITCH),0f0,0f0,400f0,300f0)
        @test hypot(newscreen[1]-oldscreen[1],newscreen[2]-oldscreen[2])>1
        P.paint_set(p,Int32(0),0.0)
        n=Int32(P.paint_get(p,Int32(1)))
        P.paint_pointer(p,Int32(0),100f0,80f0);P.paint_pointer(p,Int32(2),300f0,220f0)
        for (i,(x,y)) in enumerate(((100f0,80f0),(300f0,220f0)))
            at=P.POINTS+(n+Int32(i-1))*P.POINT_STRIDE
            screen=P.project(K.f32(p,at),K.f32(p,at+Int32(4)),K.f32(p,at+Int32(8)),K.f32(p,P.YAW),K.f32(p,P.PITCH),0f0,0f0,400f0,300f0)
            @test isapprox(screen[1],x;atol=0.01) && isapprox(screen[2],y;atol=0.01)
        end
        @test (K.f32(p,first),K.f32(p,first+Int32(4)),K.f32(p,first+Int32(8)))==world
        @test K.f32(p,first+Int32(16))==7f0 && K.i32(p,first+Int32(12))==1193046
        P.paint_ui_layout(p,10f0,20f0,320f0,1f0)
        @test P.paint_ui_height(p)==51
        @test P.paint_ui_rect(p,Int32(3),Int32(1))==47
        @test P.paint_ui_key(p,Int32(3),Int32(36))==1 && P.paint_get(p,Int32(2))==0.5
        @test P.paint_ui_key(p,Int32(3),Int32(35))==1 && P.paint_get(p,Int32(2))==30
        @test P.paint_ui_pointer(p,Int32(0),61f0,48f0)==2 && P.paint_get(p,Int32(2))==0.5
        @test P.paint_ui_pointer(p,Int32(1),247f0,48f0)==2 && P.paint_get(p,Int32(2))==30
        @test P.paint_ui_pointer(p,Int32(3),247f0,48f0)==2 && P.paint_get(p,Int32(2))==30
        @test P.paint_ui_pointer(p,Int32(0),305f0,48f0)==1
        @test P.paint_ui_pointer(p,Int32(2),305f0,48f0)==2 && P.paint_get(p,Int32(6))==1
        @test P.paint_get(p,Int32(10))==4
        @test P.paint_ui_rect(p,Int32(5),Int32(0))==162
        @test P.paint_ui_pointer(p,Int32(0),135f0,75f0)==1 && P.paint_get(p,Int32(6))==1
        @test P.paint_ui_key(p,Int32(5),Int32(35))==1 && P.paint_get(p,Int32(7))==255
        old=P.paint_get(p,Int32(3))
        @test P.paint_ui_pointer(p,Int32(0),162f0,77f0)==2
        @test P.paint_get(p,Int32(7))==0
        @test P.paint_ui_pointer(p,Int32(3),162f0,77f0)==2 && P.paint_get(p,Int32(3))==old
        @test P.paint_ui_key(p,Int32(0),Int32(27))==1 && P.paint_get(p,Int32(6))==0 && P.paint_get(p,Int32(10))==4
    end
    # An ultrawide canvas permits points behind the camera after orbiting.
    # Clip a crossing segment, and discard one with both endpoints behind it.
    GC.@preserve mem begin
        p=pointer(mem);P.paint_clear(p)
        K.f32!(p,P.YAW,0f0);K.f32!(p,P.PITCH,0f0)
        # A second stroke can use the same RGB with a different blend or opacity.
        P.paint_render(p,0f0,0f0,400f0,300f0)
        for (index,(alpha,additive)) in enumerate(((255,0),(64,0),(64,1)))
            P.paint_set(p,Int32(12),Float64(alpha))
            P.paint_set(p,Int32(13),Float64(additive))
            y=Float32(20index)
            P.paint_pointer(p,Int32(0),60f0,y)
            P.paint_pointer(p,Int32(2),200f0,y)
        end
        @test P.paint_render(p,0f0,0f0,400f0,300f0)==3
        for (index,(alpha,additive)) in enumerate(((255,0),(64,0),(64,1)))
            @test P.batch_value(p,Int32(index-1),Int32(3))==alpha
            @test P.batch_value(p,Int32(index-1),Int32(4))==additive
        end
        P.paint_clear(p)
        P.paint_render(p,0f0,0f0,10000f0,100f0)
        P.paint_pointer(p,Int32(0),4000f0,40f0);P.paint_pointer(p,Int32(2),6000f0,60f0)
        P.paint_pointer(p,Int32(0),7000f0,40f0);P.paint_pointer(p,Int32(2),9000f0,60f0)
        K.f32!(p,P.YAW,1.3f0)
        @test P.paint_render(p,0f0,0f0,10000f0,100f0)==1
        @test K.i32(p,K.LINES)==1
        @test all(isfinite,unsafe_wrap(Vector{Float32},Ptr{Float32}(p+Int(K.MESH)),Int(K.i32(p,K.USED))))
        P.paint_clear(p);K.f32!(p,P.YAW,0f0)
        P.paint_render(p,0f0,0f0,0.5f0,0.25f0)
        P.paint_pointer(p,Int32(0),0.1f0,0.2f0)
        at=P.POINTS
        sx,sy=P.project(K.f32(p,at),K.f32(p,at+Int32(4)),K.f32(p,at+Int32(8)),0f0,0f0,0f0,0f0,0.5f0,0.25f0)
        @test isapprox(sx,0.1f0;atol=1f-5) && isapprox(sy,0.2f0;atol=1f-5)
    end
    Libdl.dlopen(Vellum._wasmtime_library()) do lib
        engine=ccall(Libdl.dlsym(lib,:wasm_engine_new),Ptr{Cvoid},());mod=Ref{Ptr{Cvoid}}(C_NULL);imports=Ref(Vellum._WasmBytes(0,C_NULL))
        try
            err=ccall(Libdl.dlsym(lib,:wasmtime_module_new),Ptr{Cvoid},(Ptr{Cvoid},Ptr{UInt8},Csize_t,Ref{Ptr{Cvoid}}),engine,bytes,length(bytes),mod)
            @test err==C_NULL
            err==C_NULL || error("Wasmtime rejected drawing module")
            ccall(Libdl.dlsym(lib,:wasmtime_module_imports),Cvoid,(Ptr{Cvoid},Ref{Vellum._WasmBytes}),mod[],imports)
            @test imports[].size==0
        finally
            ccall(Libdl.dlsym(lib,:wasm_importtype_vec_delete),Cvoid,(Ref{Vellum._WasmBytes},),imports)
            mod[]==C_NULL || ccall(Libdl.dlsym(lib,:wasmtime_module_delete),Cvoid,(Ptr{Cvoid},),mod[])
            ccall(Libdl.dlsym(lib,:wasm_engine_delete),Cvoid,(Ptr{Cvoid},),engine)
        end
    end
    binary=join(string(Char(0x5c),string(b;base=16,pad=2)) for b in bytes)
    spec="(module \$paint binary \""*binary*"\")\n"*raw"""
    (assert_return (invoke $paint "batch_ptr") (i32.const 263168))
    (register "paint" $paint)
    (module $reader
      (import "paint" "memory" (memory 256 256))
      (func (export "zoom") (result f32) (f32.load (i32.const 262784)))
      (func (export "center_x") (result f32) (f32.load (i32.const 262788)))
      (func (export "hash") (result i32)
        (local $i i32) (local $count i32) (local $h i32)
        (local.set $count (i32.load (i32.const 262452)))
        (local.set $h (i32.const -2128831035))
        (block $done (loop $next
          (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
          (local.set $h (i32.mul (i32.xor (local.get $h) (i32.load (i32.add (i32.const 1310720) (i32.mul (local.get $i) (i32.const 4))))) (i32.const 16777619)))
          (local.set $i (i32.add (local.get $i) (i32.const 1))) (br $next)))
        (local.get $h)))
    (assert_return (invoke $paint "strings_render" (f64.const 1.25) (f32.const 0) (f32.const 0) (f32.const 400) (f32.const 140) (i32.const 0)) (i32.const 3))
    """*"(assert_return (invoke \$reader \"hash\") (i32.const $(hashes[1])))\n"*raw"""
    (invoke $paint "strings_set_colored" (i32.const 1))
    (assert_return (invoke $paint "strings_colored") (i32.const 1))
    (assert_return (invoke $paint "strings_render" (f64.const 1.25) (f32.const 0) (f32.const 0) (f32.const 400) (f32.const 140) (i32.const 1)) (i32.const 120))
    (assert_return (invoke $paint "batch_value" (i32.const 0) (i32.const 3)) (i32.const 255))
    (invoke $paint "paint_render" (f32.const 0) (f32.const 0) (f32.const 400) (f32.const 300))
    (invoke $paint "paint_set" (i32.const 2) (f64.const 7))
    (invoke $paint "paint_set" (i32.const 3) (f64.const 1193046))
    (invoke $paint "paint_pointer" (i32.const 0) (f32.const 150) (f32.const 150))
    (invoke $paint "paint_pointer" (i32.const 1) (f32.const 180) (f32.const 150))
    (invoke $paint "paint_pointer" (i32.const 2) (f32.const 200) (f32.const 160))
    (assert_return (invoke $paint "paint_get" (i32.const 1)) (f64.const 3))
    (assert_return (invoke $paint "paint_render" (f32.const 0) (f32.const 0) (f32.const 400) (f32.const 300)) (i32.const 1))
    (assert_return (invoke $paint "batch_value" (i32.const 0) (i32.const 2)) (i32.const 1193046))
    """*"(assert_return (invoke \$reader \"hash\") (i32.const $(hashes[2])))\n"*raw"""
    (invoke $paint "paint_set" (i32.const 3) (f64.const 1122867))
    (invoke $paint "paint_pointer" (i32.const 0) (f32.const 200) (f32.const 170))
    (invoke $paint "paint_pointer" (i32.const 1) (f32.const 220) (f32.const 180))
    (invoke $paint "paint_pointer" (i32.const 2) (f32.const 240) (f32.const 190))
    (invoke $paint "paint_pointer" (i32.const 0) (f32.const 100) (f32.const 100))
    (invoke $paint "paint_pointer" (i32.const 1) (f32.const 110) (f32.const 100))
    (invoke $paint "paint_pointer" (i32.const 3) (f32.const 110) (f32.const 100))
    (assert_return (invoke $paint "paint_get" (i32.const 1)) (f64.const 6))
    (invoke $paint "paint_set" (i32.const 0) (f64.const 1))
    (invoke $paint "paint_pointer" (i32.const 0) (f32.const 100) (f32.const 100))
    (invoke $paint "paint_pointer" (i32.const 1) (f32.const 140) (f32.const 110))
    (invoke $paint "paint_pointer" (i32.const 2) (f32.const 140) (f32.const 110))
    """*"(assert_return (invoke \$paint \"paint_render\" (f32.const 0) (f32.const 0) (f32.const 400) (f32.const 300)) (i32.const $(rotated_count[])))\n"*
         "(assert_return (invoke \$reader \"hash\") (i32.const $(hashes[3])))\n"*raw"""
    (invoke $paint "paint_clear")
    (assert_return (invoke $paint "paint_get" (i32.const 1)) (f64.const 0))
    (assert_return (invoke $paint "paint_history" (i32.const -1)) (i32.const 1))
    (assert_return (invoke $paint "paint_get" (i32.const 1)) (f64.const 6))
    (invoke $paint "paint_set" (i32.const 0) (f64.const 0))
    (invoke $paint "paint_pointer" (i32.const 0) (f32.const 80) (f32.const 80))
    (invoke $paint "paint_pointer" (i32.const 3) (f32.const 80) (f32.const 80))
    (assert_return (invoke $paint "paint_history" (i32.const 1)) (i32.const 1))
    (assert_return (invoke $paint "paint_get" (i32.const 1)) (f64.const 0))
    (invoke $paint "paint_ui_layout" (f32.const 10) (f32.const 20) (f32.const 320) (f32.const 1))
    (assert_return (invoke $paint "paint_ui_height") (f64.const 51))
    (assert_return (invoke $paint "paint_ui_rect" (i32.const 3) (i32.const 1)) (f64.const 47))
    (assert_return (invoke $paint "paint_ui_key" (i32.const 3) (i32.const 36)) (i32.const 1))
    (assert_return (invoke $paint "paint_get" (i32.const 2)) (f64.const 0.5))
    (assert_return (invoke $paint "paint_ui_key" (i32.const 3) (i32.const 35)) (i32.const 1))
    (assert_return (invoke $paint "paint_get" (i32.const 2)) (f64.const 30))
    (assert_return (invoke $paint "paint_ui_pointer" (i32.const 0) (f32.const 305) (f32.const 48)) (i32.const 1))
    (assert_return (invoke $paint "paint_ui_pointer" (i32.const 2) (f32.const 305) (f32.const 48)) (i32.const 2))
    (assert_return (invoke $paint "paint_get" (i32.const 6)) (f64.const 1))
    (assert_return (invoke $paint "paint_get" (i32.const 10)) (f64.const 4))
    (invoke $paint "paint_set" (i32.const 0) (f64.const 0))
    (invoke $paint "paint_pointer" (i32.const 0) (f32.const 60) (f32.const 20))
    (invoke $paint "paint_pointer" (i32.const 2) (f32.const 200) (f32.const 20))
    (invoke $paint "paint_set" (i32.const 12) (f64.const 64))
    (invoke $paint "paint_set" (i32.const 13) (f64.const 1))
    (invoke $paint "paint_pointer" (i32.const 0) (f32.const 60) (f32.const 40))
    (invoke $paint "paint_pointer" (i32.const 2) (f32.const 200) (f32.const 40))
    (assert_return (invoke $paint "paint_render" (f32.const 0) (f32.const 0) (f32.const 400) (f32.const 300)) (i32.const 2))
    (assert_return (invoke $paint "batch_value" (i32.const 0) (i32.const 3)) (i32.const 255))
    (assert_return (invoke $paint "batch_value" (i32.const 0) (i32.const 4)) (i32.const 0))
    (assert_return (invoke $paint "batch_value" (i32.const 1) (i32.const 3)) (i32.const 64))
    (assert_return (invoke $paint "batch_value" (i32.const 1) (i32.const 4)) (i32.const 1))
    (assert_return (invoke $paint "paint_ui_rect" (i32.const 5) (i32.const 0)) (f64.const 162))
    (assert_return (invoke $paint "paint_ui_key" (i32.const 5) (i32.const 35)) (i32.const 1))
    (assert_return (invoke $paint "paint_get" (i32.const 7)) (f64.const 255))
    (assert_return (invoke $paint "paint_ui_pointer" (i32.const 0) (f32.const 162) (f32.const 77)) (i32.const 2))
    (assert_return (invoke $paint "paint_get" (i32.const 7)) (f64.const 0))
    (assert_return (invoke $paint "paint_ui_pointer" (i32.const 3) (f32.const 162) (f32.const 77)) (i32.const 2))
    (assert_return (invoke $paint "paint_get" (i32.const 7)) (f64.const 255))
    (assert_return (invoke $paint "paint_ui_key" (i32.const 0) (i32.const 27)) (i32.const 1))
    (assert_return (invoke $paint "paint_get" (i32.const 6)) (f64.const 0))
    (assert_return (invoke $paint "paint_get" (i32.const 10)) (f64.const 4))
    (assert_return (invoke $paint "paint_wheel" (f64.const -500) (f32.const 200) (f32.const 150)) (i32.const 1))
    (assert_return (invoke $reader "zoom") (f32.const 1.5))
    (invoke $paint "paint_pan_pointer" (i32.const 0) (f32.const 200) (f32.const 150) (i32.const 1))
    (assert_return (invoke $paint "paint_wheel" (f64.const -500) (f32.const 200) (f32.const 150)) (i32.const 0))
    (invoke $paint "paint_pan_pointer" (i32.const 1) (f32.const 230) (f32.const 150) (i32.const 0))
    (assert_return (invoke $paint "paint_get" (i32.const 1)) (f64.const 4))
    (invoke $paint "paint_pan_pointer" (i32.const 3) (f32.const 230) (f32.const 150) (i32.const 0))
    (assert_return (invoke $reader "center_x") (f32.const 0))
    """
    mktempdir() do dir
        path=joinpath(dir,"paint.wast");write(path,spec)
        runtime=get(()->Vellum.Wasmtime_jll.wasmtime(),ENV,"VELLUM_WASMTIME_CLI")
        @test success(run(ignorestatus(addenv(`$runtime wast $path`,"XDG_CACHE_HOME"=>dir))))
    end
end
