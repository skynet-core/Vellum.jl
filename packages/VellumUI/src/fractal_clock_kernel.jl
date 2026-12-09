"""Allocation-free Julia Fractal Clock model and mesh generator.
Geometry follows egui's MIT/Apache-2.0 Fractal Clock at d617d03.
All offsets are relative to the supplied linear-memory base.
"""
module FractalClockKernel
const MESH=Int32(1048576);const NODES0=Int32(12100000);const NODES1=Int32(12624288);const SCRATCH=Int32(13148576)
const STARTS=Int32(128);const LENGTHS=Int32(188);const COLORS=Int32(248);const USED=Int32(308);const LINES=Int32(312);const INITIALIZED=Int32(316)
const CLOCK_TIME=Int32(72);const DRAG_START=Int32(80);const DRAG_ANGLE=Int32(88);const DRAGGING=Int32(96)
const MAX_FLOATS=Int32(65537*7*6);const PI32=Float32(pi)
@inline ptr(p::Ptr{UInt8},i::Int32)=p+Int(i)
@inline f32(p,i::Int32)=unsafe_load(Ptr{Float32}(ptr(p,i)))
@inline f32!(p,i::Int32,x::Float32)=unsafe_store!(Ptr{Float32}(ptr(p,i)),x)
@inline f64(p,i::Int32)=unsafe_load(Ptr{Float64}(ptr(p,i)))
@inline f64!(p,i::Int32,x::Float64)=unsafe_store!(Ptr{Float64}(ptr(p,i)),x)
@inline i32(p,i::Int32)=unsafe_load(Ptr{Int32}(ptr(p,i)))
@inline i32!(p,i::Int32,x::Int32)=unsafe_store!(Ptr{Int32}(ptr(p,i)),x)
@inline minf(a::Float32,b::Float32)=a<b ? a : b
@inline maxf(a::Float32,b::Float32)=a>b ? a : b
# Range-reduced Float32 polynomial. No browser math imports are required.
@inline function sine(x::Float32)::Float32
    tau=2f0*PI32;x=x-floor((x+PI32)/tau)*tau
    x=x>PI32/2f0 ? PI32-x : x< -PI32/2f0 ? -PI32-x : x
    z=x*x
    return x*(1f0+z*(-0.1666666716f0+z*(0.0083333477f0+z*(-0.0001984090f0+z*(0.0000027526f0+z*(-0.0000000239f0))))))
end
@inline cosine(x::Float32)::Float32=sine(x+PI32/2f0)
@inline function initialize!(p::Ptr{UInt8})
    if i32(p,INITIALIZED)==0
        f64!(p,Int32(0),0.25);f64!(p,Int32(8),2.5);f64!(p,Int32(16),9.0)
        f64!(p,Int32(24),0.8);f64!(p,Int32(32),0.8);f64!(p,Int32(40),0.9)
        f64!(p,Int32(48),0.0);f64!(p,Int32(56),0.0);f64!(p,Int32(64),0.0)
        f64!(p,CLOCK_TIME,0.0);i32!(p,DRAGGING,Int32(0));i32!(p,INITIALIZED,Int32(1))
    end
    return nothing
end
function clock_get(p::Ptr{UInt8},i::Int32)::Float64
    initialize!(p);return 0<=i<9 ? f64(p,i*Int32(8)) : 0.0
end
function clock_set(p::Ptr{UInt8},i::Int32,v::Float64)::Nothing
    initialize!(p)
    if 0<=i<9 && !isnan(v)
        lo=i==8 ? -1e12 : 0.0;hi=i==1 ? 5.0 : i==2 ? 14.0 : i==8 ? 1e12 : 1.0
        v=min(max(v,lo),hi);i==2 && (v=floor(v+0.5));f64!(p,i*Int32(8),v)
    end
    return nothing
end
function clock_tick(p::Ptr{UInt8},t::Float64)::Nothing
    initialize!(p);f64(p,Int32(48))==0 && f64!(p,CLOCK_TIME,t);return nothing
end
function clock_time(p::Ptr{UInt8})::Float64
    initialize!(p);return f64(p,CLOCK_TIME)
end
function clock_reset(p::Ptr{UInt8})::Nothing
    initialize!(p);f64!(p,Int32(0),0.25);f64!(p,Int32(8),2.5);f64!(p,Int32(16),9.0)
    f64!(p,Int32(24),0.8);f64!(p,Int32(32),0.8);f64!(p,Int32(40),0.9)
    f64!(p,Int32(48),0.0);f64!(p,Int32(64),0.0);i32!(p,DRAGGING,Int32(0));return nothing
end
function clock_drag(p::Ptr{UInt8},phase::Int32,x::Float64)::Nothing
    initialize!(p)
    if phase==0
        i32!(p,DRAGGING,Int32(1));f64!(p,DRAG_START,x);f64!(p,DRAG_ANGLE,f64(p,Int32(64)))
    elseif phase==1 && i32(p,DRAGGING)!=0
        f64!(p,Int32(64),f64(p,DRAG_ANGLE)+(x-f64(p,DRAG_START))*0.01)
    elseif phase==2
        i32!(p,DRAGGING,Int32(0))
    elseif phase==3 && i32(p,DRAGGING)!=0
        f64!(p,Int32(64),f64(p,DRAG_ANGLE));i32!(p,DRAGGING,Int32(0))
    end
    return nothing
end
@inline function clip!(p::Ptr{UInt8},src::Int32,n::Int32,dst::Int32,axis::Int32,limit::Float32,greater::Bool)::Int32
    out=Int32(0);a=src+(n-Int32(1))*Int32(8);ax=f32(p,a);ay=f32(p,a+Int32(4));av=axis==0 ? ax : ay;ai=greater ? av>=limit : av<=limit
    for i in Int32(0):n-Int32(1)
        b=src+i*Int32(8);bx=f32(p,b);by=f32(p,b+Int32(4));bv=axis==0 ? bx : by;bi=greater ? bv>=limit : bv<=limit
        if ai!=bi
            t=(limit-av)/(bv-av);off=dst+out*Int32(8);f32!(p,off,ax+(bx-ax)*t);f32!(p,off+Int32(4),ay+(by-ay)*t);out+=Int32(1)
        end
        if bi
            off=dst+out*Int32(8);f32!(p,off,bx);f32!(p,off+Int32(4),by);out+=Int32(1)
        end
        ax=bx;ay=by;av=bv;ai=bi
    end
    return out
end
@inline function emit!(p::Ptr{UInt8},x0::Float32,y0::Float32,x1::Float32,y1::Float32,width::Float32,vx::Float32,vy::Float32,vw::Float32,vh::Float32,scale::Float32,cx::Float32,cy::Float32,rc::Float32,rs::Float32)
    ax=x0*rc-y0*rs;ay=x0*rs+y0*rc;bx=x1*rc-y1*rs;by=x1*rs+y1*rc
    x0=cx+ax*scale;y0=cy+ay*scale;x1=cx+bx*scale;y1=cy+by*scale
    (maxf(x0,x1)<vx || minf(x0,x1)>vx+vw || maxf(y0,y1)<vy || minf(y0,y1)>vy+vh) && return nothing
    i32!(p,LINES,i32(p,LINES)+Int32(1));dx=x1-x0;dy=y1-y0;len=Base.sqrt_llvm(dx*dx+dy*dy)
    (len<=0.00001f0 || width<=0f0) && return nothing
    nx=-dy/len*width*0.5f0;ny=dx/len*width*0.5f0
    a=SCRATCH
    f32!(p,a,x0+nx);f32!(p,a+Int32(4),y0+ny);f32!(p,a+Int32(8),x1+nx);f32!(p,a+Int32(12),y1+ny)
    f32!(p,a+Int32(16),x1-nx);f32!(p,a+Int32(20),y1-ny);f32!(p,a+Int32(24),x0-nx);f32!(p,a+Int32(28),y0-ny)
    emit_polygon!(p,Int32(4),vx,vy,vw,vh)
    return nothing
end

"""Clip a convex polygon in SCRATCH and append its horizontal trapezoids.
Each scratch buffer fits 24 vertices, including the four viewport intersections.
"""
@inline function emit_polygon!(p::Ptr{UInt8},n::Int32,vx::Float32,vy::Float32,vw::Float32,vh::Float32)
    a=SCRATCH;b=a+Int32(192);ys=b+Int32(192)
    n=clip!(p,a,n,b,Int32(0),vx,true);n==0 && return nothing
    n=clip!(p,b,n,a,Int32(0),vx+vw,false);n==0 && return nothing
    n=clip!(p,a,n,b,Int32(1),vy,true);n==0 && return nothing
    n=clip!(p,b,n,a,Int32(1),vy+vh,false);n==0 && return nothing
    for i in Int32(0):n-Int32(1);f32!(p,ys+i*Int32(4),f32(p,a+i*Int32(8)+Int32(4)));end
    for i in Int32(1):n-Int32(1)
        v=f32(p,ys+i*Int32(4));j=i
        while j>0 && f32(p,ys+(j-Int32(1))*Int32(4))>v
            f32!(p,ys+j*Int32(4),f32(p,ys+(j-Int32(1))*Int32(4)));j-=Int32(1)
        end
        f32!(p,ys+j*Int32(4),v)
    end
    for band in Int32(0):n-Int32(2)
        y0=f32(p,ys+band*Int32(4));y1=f32(p,ys+(band+Int32(1))*Int32(4));y1-y0<0.00001f0 && continue
        l0=1f30;r0=-1f30;l1=1f30;r1=-1f30
        for i in Int32(0):n-Int32(1)
            u=a+i*Int32(8);j=i+Int32(1);j==n && (j=Int32(0));v=a+j*Int32(8)
            ux=f32(p,u);uy=f32(p,u+Int32(4));wx=f32(p,v);wy=f32(p,v+Int32(4));dy2=wy-uy
            abs(dy2)<0.00001f0 && continue
            lo=minf(uy,wy);hi=maxf(uy,wy)
            if y0>=lo-0.0001f0 && y0<=hi+0.0001f0
                x=ux+(wx-ux)*(y0-uy)/dy2;l0=minf(l0,x);r0=maxf(r0,x)
            end
            if y1>=lo-0.0001f0 && y1<=hi+0.0001f0
                x=ux+(wx-ux)*(y1-uy)/dy2;l1=minf(l1,x);r1=maxf(r1,x)
            end
        end
        used=i32(p,USED)
        if l0<=r0 && l1<=r1 && used+Int32(6)<=MAX_FLOATS
            off=MESH+used*Int32(4);f32!(p,off,l0);f32!(p,off+Int32(4),r0);f32!(p,off+Int32(8),l1);f32!(p,off+Int32(12),r1);f32!(p,off+Int32(16),y0);f32!(p,off+Int32(20),y1);i32!(p,USED,used+Int32(6))
        end
    end
    return nothing
end
@inline handangle(seconds::Float64,period::Float64)::Float32 = 2f0*PI32*Float32((seconds-floor(seconds/period)*period)/period)-PI32/2f0
@inline function gen!(p::Ptr{UInt8},seconds::Float64,x::Float32,y::Float32,w::Float32,h::Float32,zoom::Float32,width::Float32,depth::Int32,length_factor::Float32,luminance_factor::Float32,width_factor::Float32,rc::Float32,rs::Float32)::Int32
    initialize!(p);i32!(p,USED,Int32(0));i32!(p,LINES,Int32(0))
    for i in Int32(0):Int32(14)
        i32!(p,STARTS+i*Int32(4),Int32(0));i32!(p,LENGTHS+i*Int32(4),Int32(0));i32!(p,COLORS+i*Int32(4),Int32(0))
    end
    (w<=0 || h<=0 || zoom<=0) && return Int32(0)
    depth=clamp(depth,Int32(0),Int32(14));cx=x+w/2f0;cy=y+h/2f0;scale=minf(w,h)*maxf(0f0,zoom)
    a0=handangle(seconds,60.0);a1=handangle(seconds,3600.0);a2=handangle(seconds,43200.0)
    dx0=length_factor*cosine(a0);dy0=length_factor*sine(a0);dx1=length_factor*cosine(a1);dy1=length_factor*sine(a1);dx2=0.5f0*cosine(a2);dy2=0.5f0*sine(a2)
    i32!(p,COLORS,Int32(255));emit!(p,0f0,0f0,dx0,dy0,width,x,y,w,h,scale,cx,cy,rc,rs);emit!(p,0f0,0f0,dx1,dy1,width,x,y,w,h,scale,cx,cy,rc,rs);emit!(p,0f0,0f0,dx2,dy2,width,x,y,w,h,scale,cx,cy,rc,rs)
    i32!(p,LENGTHS,i32(p,USED))
    f32!(p,NODES0,dx0);f32!(p,NODES0+Int32(4),dy0);f32!(p,NODES0+Int32(8),dx0);f32!(p,NODES0+Int32(12),dy0)
    f32!(p,NODES0+Int32(16),dx1);f32!(p,NODES0+Int32(20),dy1);f32!(p,NODES0+Int32(24),dx1);f32!(p,NODES0+Int32(28),dy1)
    r0=a0-a2+PI32;r1=a1-a2+PI32;rr0=length_factor*cosine(r0);ri0=length_factor*sine(r0);rr1=length_factor*cosine(r1);ri1=length_factor*sine(r1)
    lum=0.7f0;n=Int32(2);src=NODES0;dst=NODES1
    for level in Int32(1):depth
        lum*=luminance_factor;width*=width_factor;shade=Base.unsafe_trunc(Int32,255f0*lum+0.5f0);shade<=0 && break
        start=i32(p,USED);i32!(p,STARTS+level*Int32(4),start);i32!(p,COLORS+level*Int32(4),shade);out=Int32(0)
        for r in Int32(0):Int32(1)
            rr=r==0 ? rr0 : rr1;ri=r==0 ? ri0 : ri1
            for i in Int32(0):n-Int32(1)
                pos=src+i*Int32(16);px=f32(p,pos);py=f32(p,pos+Int32(4));dx=f32(p,pos+Int32(8));dy=f32(p,pos+Int32(12))
                ndx=rr*dx-ri*dy;ndy=ri*dx+rr*dy;ex=px+ndx;ey=py+ndy
                emit!(p,px,py,ex,ey,width,x,y,w,h,scale,cx,cy,rc,rs)
                if out<Int32(32768)
                    pos=dst+out*Int32(16);f32!(p,pos,ex);f32!(p,pos+Int32(4),ey);f32!(p,pos+Int32(8),ndx);f32!(p,pos+Int32(12),ndy);out+=Int32(1)
                end
            end
        end
        i32!(p,LENGTHS+level*Int32(4),i32(p,USED)-start);tmp=src;src=dst;dst=tmp;n=out
    end
    return i32(p,LINES)
end
function clock_generate(p::Ptr{UInt8},seconds::Float64,x::Float32,y::Float32,w::Float32,h::Float32,zoom::Float32,width::Float32,depth::Int32,length_factor::Float32,luminance_factor::Float32,width_factor::Float32)::Int32
    return gen!(p,seconds,x,y,w,h,zoom,width,depth,length_factor,luminance_factor,width_factor,1f0,0f0)
end
function clock_render(p::Ptr{UInt8},x::Float32,y::Float32,w::Float32,h::Float32)::Int32
    initialize!(p); angle=Float32(f64(p,Int32(64)))
    return gen!(p,f64(p,CLOCK_TIME),x,y,w,h,Float32(f64(p,Int32(0))),Float32(f64(p,Int32(8))),Base.unsafe_trunc(Int32,f64(p,Int32(16))),Float32(f64(p,Int32(24))),Float32(f64(p,Int32(32))),Float32(f64(p,Int32(40))),cosine(angle),sine(angle))
end
function clock_level_start(p::Ptr{UInt8},i::Int32)::Int32
    return 0<=i<15 ? i32(p,STARTS+i*Int32(4)) : Int32(0)
end
function clock_level_length(p::Ptr{UInt8},i::Int32)::Int32
    return 0<=i<15 ? i32(p,LENGTHS+i*Int32(4)) : Int32(0)
end
function clock_level_color(p::Ptr{UInt8},i::Int32)::Int32
    return 0<=i<15 ? i32(p,COLORS+i*Int32(4)) : Int32(0)
end
end
