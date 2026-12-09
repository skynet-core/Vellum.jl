"""Julia-owned stroke/animation state and bounded trapezoid batches.

Storage is relative to the supplied memory base. Batches contain five i32s:
float offset, float count, packed RGB, alpha byte, and additive flag. The mesh
format is the same six-Float32 trapezoid layout used by Vellum DataDrawing.
"""
module PaintGeometryKernel
using ..FractalClockKernel
const K=FractalClockKernel
const INIT=Int32(512);const MODE=Int32(516);const COUNT=Int32(520);const WIDTH=Int32(524);const COLOR=Int32(528)
const YAW=Int32(532);const PITCH=Int32(536);const VIEWX=Int32(540);const VIEWY=Int32(544);const VIEWW=Int32(548);const VIEWH=Int32(552)
const DOWNX=Int32(556);const DOWNY=Int32(560);const DOWNYAW=Int32(564);const DOWNPITCH=Int32(568);const DOWNCOUNT=Int32(572);const CAPTURED=Int32(576);const STRINGS_COLORED=Int32(580);const BATCH_COUNT=Int32(584);const DOWNMODE=Int32(588)
const UI_OPEN=Int32(592);const UI_CAPTURE=Int32(596);const UI_SAVED_COLOR=Int32(600);const UI_SAVED_WIDTH=Int32(604);const UI_X=Int32(608);const UI_Y=Int32(612);const UI_W=Int32(616);const UI_SCALE=Int32(620);const UI_FOCUS=Int32(624);const PLANE_COLOR=Int32(628)
const BRUSH_ALPHA=Int32(632);const BRUSH_ADDITIVE=Int32(636)
const ZOOM=Int32(640);const CENTERX=Int32(644);const CENTERY=Int32(648);const CENTERZ=Int32(652)
const DOWNCENTERX=Int32(656);const DOWNCENTERY=Int32(660);const DOWNCENTERZ=Int32(664)
# History records and point payloads occupy a separate bounded ring beyond
# the shared renderer and input workspace. A full canvas fits twice in the pool.
const HISTORY_HEAD=Int32(668);const HISTORY_LENGTH=Int32(672);const HISTORY_CURSOR=Int32(676)
const HISTORY_USED=Int32(680);const HISTORY_TAIL=Int32(684)
const BATCHES=Int32(1024);const POINTS=Int32(500000);const POINT_STRIDE=Int32(24);const MAX_POINTS=Int32(20000);const MAX_BATCHES=Int32(20000)
const HISTORY_RECORDS=Int32(14000000);const HISTORY_RECORD_STRIDE=Int32(12);const HISTORY_RECORD_LIMIT=Int32(20000)
const HISTORY_DATA=HISTORY_RECORDS+HISTORY_RECORD_STRIDE*HISTORY_RECORD_LIMIT
const HISTORY_POINT_LIMIT=Int32(40000);const WORKSPACE_SIZE=HISTORY_DATA+POINT_STRIDE*HISTORY_POINT_LIMIT
const HISTORY_STROKE=Int32(0);const HISTORY_CLEAR=Int32(1)
const GESTURE_PAINT=Int32(0);const GESTURE_ROTATE=Int32(1);const GESTURE_PAN=Int32(2)
@inline function init!(p::Ptr{UInt8})
    if K.i32(p,INIT)==0
        K.i32!(p,INIT,Int32(1));K.i32!(p,MODE,Int32(0));K.i32!(p,COUNT,Int32(0));K.f32!(p,WIDTH,2f0);K.i32!(p,COLOR,Int32(0x58ba98))
        K.f32!(p,YAW,0.35f0);K.f32!(p,PITCH,0.25f0);K.i32!(p,CAPTURED,Int32(0));K.i32!(p,STRINGS_COLORED,Int32(0));K.i32!(p,BATCH_COUNT,Int32(0));K.i32!(p,UI_OPEN,Int32(0));K.i32!(p,UI_CAPTURE,Int32(0));K.i32!(p,UI_FOCUS,Int32(0));K.i32!(p,PLANE_COLOR,Int32(-1));K.i32!(p,BRUSH_ALPHA,Int32(255));K.i32!(p,BRUSH_ADDITIVE,Int32(0));K.f32!(p,UI_SCALE,1f0);K.f32!(p,UI_W,400f0)
        K.f32!(p,ZOOM,1f0);K.f32!(p,CENTERX,0f0);K.f32!(p,CENTERY,0f0);K.f32!(p,CENTERZ,0f0)
        K.f32!(p,VIEWX,0f0);K.f32!(p,VIEWY,0f0);K.f32!(p,VIEWW,1f0);K.f32!(p,VIEWH,1f0)
    end
    return nothing
end
@inline function batch!(p::Ptr{UInt8},start::Int32,color::Int32,alpha::Int32,additive::Int32)
    count=K.i32(p,BATCH_COUNT);len=K.i32(p,K.USED)-start
    if len>0 && count<MAX_BATCHES
        o=BATCHES+count*Int32(20);K.i32!(p,o,start);K.i32!(p,o+Int32(4),len);K.i32!(p,o+Int32(8),color);K.i32!(p,o+Int32(12),alpha);K.i32!(p,o+Int32(16),additive);K.i32!(p,BATCH_COUNT,count+Int32(1))
    end
    return nothing
end
function batch_count(p::Ptr{UInt8})::Int32
    init!(p);return K.i32(p,BATCH_COUNT)
end
function batch_value(p::Ptr{UInt8},index::Int32,field::Int32)::Int32
    init!(p);return 0<=index<K.i32(p,BATCH_COUNT) && 0<=field<5 ? K.i32(p,BATCHES+index*Int32(20)+field*Int32(4)) : Int32(0)
end
function strings_set_colored(p::Ptr{UInt8},v::Int32)::Nothing
    init!(p);K.i32!(p,STRINGS_COLORED,v==0 ? Int32(0) : Int32(1));return nothing
end
function strings_colored(p::Ptr{UInt8})::Int32
    init!(p);return K.i32(p,STRINGS_COLORED)
end
@inline function rgb_gradient(t::Float32)::Int32
    t=abs(2f0*t-1f0)
    r=Base.unsafe_trunc(Int32,91f0+(245f0-91f0)*t)
    g=Base.unsafe_trunc(Int32,206f0+(169f0-206f0)*t)
    b=Base.unsafe_trunc(Int32,250f0+(184f0-250f0)*t)
    return (r<<16)|(g<<8)|b
end
@inline function strings_render(p::Ptr{UInt8},time::Float64,x::Float32,y::Float32,w::Float32,h::Float32,dark::Int32)::Int32
    init!(p);K.i32!(p,K.USED,Int32(0));K.i32!(p,K.LINES,Int32(0));K.i32!(p,BATCH_COUNT,Int32(0))
    (w<=0 || h<=0 || !isfinite(time)) && return Int32(0)
    colored=K.i32(p,STRINGS_COLORED)!=0
    for m in Int32(0):Int32(2)
        mode=m==0 ? Int32(2) : m==1 ? Int32(3) : Int32(5)
        mf=Float32(mode);phase=time*1.5*Float64(mode);phase=phase-floor(phase/(2*pi))*(2*pi);amp=K.sine(Float32(phase))/mf;prevx=x;prevy=y+h/2f0
        start=K.i32(p,K.USED)
        for i in Int32(1):Int32(120)
            t=Float32(i)/120f0;xx=x+t*w;yy=y+h/2f0+amp*K.sine(t*K.PI32*mf)*h/2f0
            K.emit!(p,prevx,prevy,xx,yy,10f0/mf,x,y,w,h,1f0,0f0,0f0,1f0,0f0)
            if colored && rem(i,Int32(3))==0
                batch!(p,start,rgb_gradient((Float32(i)-1.5f0)/120f0),Int32(255),Int32(0))
                start=K.i32(p,K.USED)
            end
            prevx=xx;prevy=yy
        end
        if !colored
            batch!(p,start,dark!=0 ? Int32(0xc4c4c4) : Int32(0),dark!=0 ? Int32(0) : Int32(240),dark!=0 ? Int32(1) : Int32(0))
        end
    end
    return K.i32(p,BATCH_COUNT)
end
"""Read mode, point count, brush width/RGB, camera yaw/pitch, picker-open, R/G/B, or focused control (slots 0–10)."""
@inline function paint_get(p::Ptr{UInt8},slot::Int32)::Float64
    init!(p)
    slot==12 && return Float64(K.i32(p,BRUSH_ALPHA))
    slot==13 && return Float64(K.i32(p,BRUSH_ADDITIVE))
    return slot==0 ? Float64(K.i32(p,MODE)) : slot==1 ? Float64(K.i32(p,COUNT)) : slot==2 ? Float64(K.f32(p,WIDTH)) : slot==3 ? Float64(K.i32(p,COLOR)) : slot==4 ? Float64(K.f32(p,YAW)) : slot==5 ? Float64(K.f32(p,PITCH)) : slot==6 ? Float64(K.i32(p,UI_OPEN)) : slot>=7 && slot<=9 ? Float64((K.i32(p,COLOR) >> (Int32(8)*(Int32(9)-slot))) & Int32(255)) : slot==10 ? Float64(K.i32(p,UI_FOCUS)) : 0.0
end
"""Set paint/rotate mode, brush width or RGB without changing existing strokes."""
@inline function paint_set(p::Ptr{UInt8},slot::Int32,value::Float64)::Nothing
    init!(p);isfinite(value) || return nothing
    if slot==0
        K.i32!(p,MODE,value==0 ? Int32(0) : Int32(1))
    elseif slot==2
        K.f32!(p,WIDTH,Float32(min(max(value,0.5),30.0)))
    elseif slot==3
        K.i32!(p,COLOR,Base.unsafe_trunc(Int32,min(max(value,0.0),16777215.0)))
    elseif slot==12
        K.i32!(p,BRUSH_ALPHA,Base.unsafe_trunc(Int32,clamp(value,0.0,255.0)+0.5))
    elseif slot==13
        K.i32!(p,BRUSH_ADDITIVE,Int32(value!=0))
    elseif slot==11
        K.i32!(p,PLANE_COLOR,Base.unsafe_trunc(Int32,min(max(value,-1.0),16777215.0)))
    end
    return nothing
end
@inline history_record(index::Int32)=HISTORY_RECORDS+rem(index,HISTORY_RECORD_LIMIT)*HISTORY_RECORD_STRIDE
@inline history_point(index::Int32)=HISTORY_DATA+rem(index,HISTORY_POINT_LIMIT)*POINT_STRIDE
@inline function history_drop_redo!(p::Ptr{UInt8})
    head=K.i32(p,HISTORY_HEAD);cursor=K.i32(p,HISTORY_CURSOR);len=K.i32(p,HISTORY_LENGTH)
    while len>cursor
        at=history_record(head+len-Int32(1));n=K.i32(p,at+Int32(8))
        K.i32!(p,HISTORY_TAIL,K.i32(p,at+Int32(4)));K.i32!(p,HISTORY_USED,K.i32(p,HISTORY_USED)-n)
        len-=Int32(1)
    end
    K.i32!(p,HISTORY_LENGTH,len);return nothing
end
@inline function history_commit!(p::Ptr{UInt8},kind::Int32,start::Int32,n::Int32)
    n<=0 && return nothing
    history_drop_redo!(p)
    head=K.i32(p,HISTORY_HEAD);len=K.i32(p,HISTORY_LENGTH);used=K.i32(p,HISTORY_USED)
    while len>=HISTORY_RECORD_LIMIT || used+n>HISTORY_POINT_LIMIT
        at=history_record(head);used-=K.i32(p,at+Int32(8));head=rem(head+Int32(1),HISTORY_RECORD_LIMIT);len-=Int32(1)
    end
    tail=K.i32(p,HISTORY_TAIL);at=history_record(head+len)
    K.i32!(p,at,kind);K.i32!(p,at+Int32(4),tail);K.i32!(p,at+Int32(8),n)
    for i in Int32(0):n-Int32(1)
        dst=history_point(tail+i);src=POINTS+(start+i)*POINT_STRIDE
        for word in Int32(0):Int32(5)
            K.i32!(p,dst+word*Int32(4),K.i32(p,src+word*Int32(4)))
        end
    end
    len+=Int32(1);K.i32!(p,HISTORY_HEAD,head);K.i32!(p,HISTORY_LENGTH,len);K.i32!(p,HISTORY_CURSOR,len)
    K.i32!(p,HISTORY_USED,used+n);K.i32!(p,HISTORY_TAIL,rem(tail+n,HISTORY_POINT_LIMIT));return nothing
end
@inline function history_restore_points!(p::Ptr{UInt8},at::Int32,dest::Int32)
    offset=K.i32(p,at+Int32(4));n=K.i32(p,at+Int32(8))
    for i in Int32(0):n-Int32(1)
        src=history_point(offset+i);dst=POINTS+(dest+i)*POINT_STRIDE
        for word in Int32(0):Int32(5)
            K.i32!(p,dst+word*Int32(4),K.i32(p,src+word*Int32(4)))
        end
    end
    return nothing
end
@inline function cancel_paint_gesture!(p::Ptr{UInt8})
    if K.i32(p,CAPTURED)!=0
        if K.i32(p,DOWNMODE)==GESTURE_PAINT
            K.i32!(p,COUNT,K.i32(p,DOWNCOUNT))
        elseif K.i32(p,DOWNMODE)==GESTURE_ROTATE
            K.f32!(p,YAW,K.f32(p,DOWNYAW));K.f32!(p,PITCH,K.f32(p,DOWNPITCH))
        else
            K.f32!(p,CENTERX,K.f32(p,DOWNCENTERX));K.f32!(p,CENTERY,K.f32(p,DOWNCENTERY));K.f32!(p,CENTERZ,K.f32(p,DOWNCENTERZ))
        end
        K.i32!(p,CAPTURED,Int32(0))
    end
    return nothing
end
"""Undo (direction -1) or redo (direction 1), returning whether it changed the painting."""
@inline function paint_history(p::Ptr{UInt8},direction::Int32)::Int32
    init!(p)
    if K.i32(p,CAPTURED)!=0
        if direction<0 && K.i32(p,DOWNMODE)==GESTURE_PAINT
            changed=K.i32(p,COUNT)!=K.i32(p,DOWNCOUNT)
            cancel_paint_gesture!(p);return changed ? Int32(1) : Int32(0)
        end
        return Int32(0)
    end
    cursor=K.i32(p,HISTORY_CURSOR);len=K.i32(p,HISTORY_LENGTH);head=K.i32(p,HISTORY_HEAD)
    if direction<0 && cursor>0
        at=history_record(head+cursor-Int32(1));n=K.i32(p,at+Int32(8))
        if K.i32(p,at)==HISTORY_STROKE
            K.i32!(p,COUNT,K.i32(p,COUNT)-n)
        else
            history_restore_points!(p,at,Int32(0));K.i32!(p,COUNT,n)
        end
        K.i32!(p,HISTORY_CURSOR,cursor-Int32(1));return Int32(1)
    elseif direction>0 && cursor<len
        at=history_record(head+cursor);n=K.i32(p,at+Int32(8))
        if K.i32(p,at)==HISTORY_STROKE
            count=K.i32(p,COUNT);history_restore_points!(p,at,count);K.i32!(p,COUNT,count+n)
        else
            K.i32!(p,COUNT,Int32(0))
        end
        K.i32!(p,HISTORY_CURSOR,cursor+Int32(1));return Int32(1)
    end
    return Int32(0)
end
@inline function paint_clear(p::Ptr{UInt8})::Nothing
    init!(p);K.i32(p,CAPTURED)!=0 && cancel_paint_gesture!(p)
    count=K.i32(p,COUNT)
    if count>0
        history_commit!(p,HISTORY_CLEAR,Int32(0),count);K.i32!(p,COUNT,Int32(0))
    end
    return nothing
end
# World points are rotated into camera space; the camera-facing drawing plane
# passes through the camera center. Keeping its camera-space depth at zero means input
# remains well-defined even when a world axis is edge-on.
@inline function camera_point(px::Float32,py::Float32,pz::Float32,sy::Float32,cy::Float32,sp::Float32,cp::Float32)
    xx=px*cy+pz*sy;zz=-px*sy+pz*cy
    return (xx,py*cp-zz*sp,py*sp+zz*cp)
end
@inline function screen_point(xx::Float32,yy::Float32,depth::Float32,x::Float32,y::Float32,w::Float32,h::Float32)
    unit=K.minf(w,h)*0.35f0*2.6f0/(2.6f0+depth*0.35f0)
    return (x+w/2f0+xx*unit,y+h/2f0-yy*unit)
end
@inline function project(px::Float32,py::Float32,pz::Float32,yaw::Float32,pitch::Float32,x::Float32,y::Float32,w::Float32,h::Float32)
    xx,yy,depth=camera_point(px,py,pz,K.sine(yaw),K.cosine(yaw),K.sine(pitch),K.cosine(pitch))
    return screen_point(xx,yy,depth,x,y,w,h)
end
@inline function unproject(p::Ptr{UInt8},x::Float32,y::Float32)
    vx=K.f32(p,VIEWX);vy=K.f32(p,VIEWY);vw=K.f32(p,VIEWW);vh=K.f32(p,VIEWH)
    unit=K.minf(vw,vh)*0.35f0*K.f32(p,ZOOM)
    # Pointer capture may continue beyond the canvas; constrain it to the view.
    u=(K.minf(vx+vw,K.maxf(vx,x))-vx-vw/2f0)/unit
    v=(vy+vh/2f0-K.minf(vy+vh,K.maxf(vy,y)))/unit
    yaw=K.f32(p,YAW);pitch=K.f32(p,PITCH);sy=K.sine(yaw);cy=K.cosine(yaw);sp=K.sine(pitch);cp=K.cosine(pitch)
    return (K.f32(p,CENTERX)+u*cy+v*sp*sy,K.f32(p,CENTERY)+v*cp,K.f32(p,CENTERZ)+u*sy-v*sp*cy)
end
@inline function append_point!(p::Ptr{UInt8},x::Float32,y::Float32,start::Bool)
    count=K.i32(p,COUNT);count>=MAX_POINTS && return nothing
    (K.f32(p,VIEWW)<=0f0 || K.f32(p,VIEWH)<=0f0) && return nothing
    px,py,pz=unproject(p,x,y)
    if !start && count>0
        prev=POINTS+(count-Int32(1))*POINT_STRIDE
        abs(px-K.f32(p,prev))+abs(py-K.f32(p,prev+Int32(4)))+abs(pz-K.f32(p,prev+Int32(8)))<0.00001f0 && return nothing
    end
    # The last point word retains its start flag, opacity byte and blending mode.
    flags=(K.i32(p,BRUSH_ALPHA)<<1) | (K.i32(p,BRUSH_ADDITIVE)<<9) | Int32(start)
    at=POINTS+count*POINT_STRIDE;K.f32!(p,at,px);K.f32!(p,at+Int32(4),py);K.f32!(p,at+Int32(8),pz);K.i32!(p,at+Int32(12),K.i32(p,COLOR));K.f32!(p,at+Int32(16),K.f32(p,WIDTH));K.i32!(p,at+Int32(20),flags);K.i32!(p,COUNT,count+Int32(1));return nothing
end
"""Apply a raw logical pointer: 0 down, 1 move, 2 up, 3 cancel."""
@inline function paint_pointer(p::Ptr{UInt8},phase::Int32,x::Float32,y::Float32,pan::Int32=Int32(0))::Nothing
    init!(p)
    phase!=3 && (!isfinite(x) || !isfinite(y)) && return nothing
    if phase==0
        K.i32(p,CAPTURED)!=0 && cancel_paint_gesture!(p)
        K.i32!(p,CAPTURED,Int32(1));K.f32!(p,DOWNX,x);K.f32!(p,DOWNY,y);K.f32!(p,DOWNYAW,K.f32(p,YAW));K.f32!(p,DOWNPITCH,K.f32(p,PITCH));K.i32!(p,DOWNCOUNT,K.i32(p,COUNT));K.i32!(p,DOWNMODE,pan!=0 ? GESTURE_PAN : K.i32(p,MODE))
        K.f32!(p,DOWNCENTERX,K.f32(p,CENTERX));K.f32!(p,DOWNCENTERY,K.f32(p,CENTERY));K.f32!(p,DOWNCENTERZ,K.f32(p,CENTERZ))
        K.i32(p,DOWNMODE)==GESTURE_PAINT && append_point!(p,x,y,true)
    elseif K.i32(p,CAPTURED)!=0
        if phase==3
            cancel_paint_gesture!(p)
        elseif phase==1 || phase==2
            if K.i32(p,DOWNMODE)==GESTURE_PAINT
                append_point!(p,x,y,false)
            elseif K.i32(p,DOWNMODE)==GESTURE_PAN
                unit=K.minf(K.f32(p,VIEWW),K.f32(p,VIEWH))*0.35f0*K.f32(p,ZOOM)
                if unit>0f0
                    u=(K.f32(p,DOWNX)-x)/unit
                    v=(y-K.f32(p,DOWNY))/unit
                    sy=K.sine(K.f32(p,YAW));cy=K.cosine(K.f32(p,YAW))
                    sp=K.sine(K.f32(p,PITCH));cp=K.cosine(K.f32(p,PITCH))
                    K.f32!(p,CENTERX,K.f32(p,DOWNCENTERX)+u*cy+v*sp*sy)
                    K.f32!(p,CENTERY,K.f32(p,DOWNCENTERY)+v*cp)
                    K.f32!(p,CENTERZ,K.f32(p,DOWNCENTERZ)+u*sy-v*sp*cy)
                end
            else
                K.f32!(p,YAW,K.f32(p,DOWNYAW)+(x-K.f32(p,DOWNX))*0.01f0)
                K.f32!(p,PITCH,K.minf(1.3f0,K.maxf(-1.3f0,K.f32(p,DOWNPITCH)+(y-K.f32(p,DOWNY))*0.01f0)))
            end
            if phase==2
                K.i32(p,DOWNMODE)==GESTURE_PAINT && history_commit!(p,HISTORY_STROKE,K.i32(p,DOWNCOUNT),K.i32(p,COUNT)-K.i32(p,DOWNCOUNT))
                K.i32!(p,CAPTURED,Int32(0))
            end
        end
    end
    return nothing
end
"""Apply a bounded wheel zoom in logical pixels."""
@inline function paint_wheel(p::Ptr{UInt8},delta::Float64,x::Float32,y::Float32)::Int32
    init!(p);(isfinite(delta) && isfinite(x) && isfinite(y) && K.f32(p,VIEWW)>0 && K.f32(p,VIEWH)>0) || return Int32(0)
    bx,by,bz=unproject(p,x,y)
    d=Float32(clamp(delta,-1000.0,1000.0));factor=1f0+abs(d)*0.001f0
    oldzoom=K.f32(p,ZOOM);zoom=clamp(oldzoom*(d<0f0 ? factor : 1f0/factor),0.1f0,10f0)
    (zoom==oldzoom || K.i32(p,CAPTURED)!=0) && return Int32(0)
    K.f32!(p,ZOOM,zoom)
    ax,ay,az=unproject(p,x,y)
    K.f32!(p,CENTERX,K.f32(p,CENTERX)+bx-ax)
    K.f32!(p,CENTERY,K.f32(p,CENTERY)+by-ay)
    K.f32!(p,CENTERZ,K.f32(p,CENTERZ)+bz-az)
    return Int32(1)
end
# The clock's two temporary node buffers also fit 2D projected samples and the
# filtered centerline. Corner cutting emits at most two samples per source point.
@inline function vertex(p, buffer, i)
    at = buffer + Int32(8)*i
    return K.f32(p,at), K.f32(p,at+Int32(4))
end

@inline function vertex!(p, buffer, i, x, y)
    at = buffer + Int32(8)*i
    K.f32!(p,at,x)
    K.f32!(p,at+Int32(4),y)
    return nothing
end

@inline function append_projected!(p, n, x, y)
    if n > 0
        px, py = vertex(p, K.NODES0, n-Int32(1))
        (x-px)^2 + (y-py)^2 <= 1f-8 && return n
    end
    vertex!(p, K.NODES0, n, x, y)
    return n+Int32(1)
end

@inline function smooth_projected!(p, n, radius)
    # Reject sub-brush input jitter while retaining the actual pen endpoints.
    spacing = clamp(radius*0.5f0, 0.5f0, 4f0)
    kept = Int32(1)
    px, py = vertex(p,K.NODES0,Int32(0))
    for i in Int32(1):n-Int32(2)
        x, y = vertex(p,K.NODES0,i)
        if (x-px)^2 + (y-py)^2 >= spacing*spacing
            vertex!(p,K.NODES0,kept,x,y)
            kept += Int32(1)
            px, py = x, y
        end
    end
    if n > 1
        x, y = vertex(p,K.NODES0,n-Int32(1))
        if kept > 1 && (x-px)^2+(y-py)^2 < spacing*spacing
            kept -= Int32(1)
        end
        kept = append_projected!(p,kept,x,y)
    end
    x, y = vertex(p,K.NODES0,Int32(0))
    vertex!(p,K.NODES1,Int32(0),x,y)
    count = Int32(1)
    # Bound each corner cut to preserve the shape of sparsely sampled turns.
    for i in Int32(1):kept-Int32(2)
        ax, ay = vertex(p,K.NODES0,i-Int32(1))
        x, y = vertex(p,K.NODES0,i)
        bx, by = vertex(p,K.NODES0,i+Int32(1))
        ux, uy = x-ax, y-ay
        vx, vy = bx-x, by-y
        incoming = Base.sqrt_llvm(ux*ux+uy*uy)
        outgoing = Base.sqrt_llvm(vx*vx+vy*vy)
        # At a turnaround the parallel sides of a ribbon switch places.
        # Mark it with a repeated sample so the mesh can round its exterior.
        if ux*vx+uy*vy <= -0.5f0*incoming*outgoing
            vertex!(p,K.NODES1,count,x,y)
            vertex!(p,K.NODES1,count+Int32(1),x,y)
            count += Int32(2)
            continue
        end
        for side in Int32(0):Int32(1)
            dx, dy = side == 0 ? (ax-x,ay-y) : (bx-x,by-y)
            cut = min(0.25f0, radius / (side == 0 ? incoming : outgoing))
            vertex!(p,K.NODES1,count,x+dx*cut,y+dy*cut)
            count += Int32(1)
        end
    end
    if kept > 1
        x, y = vertex(p,K.NODES0,kept-Int32(1))
        vertex!(p,K.NODES1,count,x,y)
        count += Int32(1)
    end
    return count
end

@inline function segment_direction(p,i)
    x, y = vertex(p,K.NODES1,i)
    bx, by = vertex(p,K.NODES1,i+Int32(1))
    dx, dy = bx-x, by-y
    len = Base.sqrt_llvm(dx*dx + dy*dy)
    return len > 1f-5 ? (dx/len,dy/len) : (1f0,0f0)
end

@inline function stroke_mesh!(p,n,width,vx,vy,vw,vh)
    n == 0 && return nothing
    radius = width*0.5f0
    count = smooth_projected!(p,n,radius)
    x, y = vertex(p,K.NODES1,Int32(0))
    dx, dy = count == 1 ? (1f0,0f0) : segment_direction(p,Int32(0))
    ox, oy = -dy*radius, dx*radius
    for i in Int32(0):count
        if i == 0 || i == count
            # A half-disk shares its diameter with the first/last quad.
            # The two halves give a click its full brush footprint.
            reach = i == 0 ? -radius : radius
            for j in Int32(0):Int32(8)
                c = j == 0 ? 1f0 : j == 8 ? -1f0 : K.cosine(Float32(j)*(K.PI32/8f0))
                s = j == 0 || j == 8 ? 0f0 : K.sine(Float32(j)*(K.PI32/8f0))
                vertex!(p,K.SCRATCH,j,x+ox*c+dx*(reach*s),y+oy*c+dy*(reach*s))
            end
            vertices = Int32(9)
        else
            bx, by = vertex(p,K.NODES1,i)
            if bx == x && by == y && i < count-Int32(1)
                # Start a fresh cross section for the outgoing segment. Fill
                # the exterior sector once, including a half-disk for a U-turn.
                tx, ty = segment_direction(p,i)
                side = dx*ty-dy*tx >= 0f0 ? -1f0 : 1f0
                ax, ay = -dy*side, dx*side
                ex, ey = -ty*side, tx*side
                mx, my = dx-tx, dy-ty
                ml = Base.sqrt_llvm(mx*mx+my*my)
                if ml > 1f-5
                    mx, my = mx/ml, my/ml
                else
                    mx, my = ax, ay
                end
                vertex!(p,K.SCRATCH,Int32(0),x,y)
                for j in Int32(0):Int32(8)
                    t = Float32(j % Int32(4))/4f0
                    rx, ry = j < 4 ? (ax+(mx-ax)*t,ay+(my-ay)*t) :
                        j < 8 ? (mx+(ex-mx)*t,my+(ey-my)*t) : (ex,ey)
                    norm = Base.sqrt_llvm(rx*rx+ry*ry)
                    vertex!(p,K.SCRATCH,j+Int32(1),x+radius*rx/norm,y+radius*ry/norm)
                end
                dx, dy = tx, ty
                ox, oy = -ty*radius, tx*radius
                vertices = Int32(10)
            else
                nx, ny = -dy*radius, dx*radius
                if i < count-Int32(1)
                    cx, cy = vertex(p,K.NODES1,i+Int32(1))
                    if cx != bx || cy != by
                        tx, ty = segment_direction(p,i)
                        # Both neighboring quads use this same cross section.
                        denom = max(0.5f0,1f0+dx*tx+dy*ty)
                        nx, ny = -(dy+ty)*radius/denom, (dx+tx)*radius/denom
                        dx, dy = tx, ty
                    end
                end
                vertex!(p,K.SCRATCH,Int32(0),x+ox,y+oy)
                vertex!(p,K.SCRATCH,Int32(1),bx+nx,by+ny)
                vertex!(p,K.SCRATCH,Int32(2),bx-nx,by-ny)
                vertex!(p,K.SCRATCH,Int32(3),x-ox,y-oy)
                x, y, ox, oy = bx, by, nx, ny
                vertices = Int32(4)
            end
        end
        K.emit_polygon!(p,vertices,vx,vy,vw,vh)
    end
    return nothing
end

@inline function paint_render(p::Ptr{UInt8},x::Float32,y::Float32,w::Float32,h::Float32)::Int32
    init!(p);K.f32!(p,VIEWX,x);K.f32!(p,VIEWY,y);K.f32!(p,VIEWW,w);K.f32!(p,VIEWH,h)
    K.i32!(p,K.USED,Int32(0));K.i32!(p,K.LINES,Int32(0));K.i32!(p,BATCH_COUNT,Int32(0))
    (w<=0 || h<=0) && return Int32(0)
    count=K.i32(p,COUNT);yaw=K.f32(p,YAW);pitch=K.f32(p,PITCH);active_color=Int32(-1);active_material=Int32(0);active_width=0f0;batch_start=Int32(0)
    zoom=K.f32(p,ZOOM);centerx=K.f32(p,CENTERX);centery=K.f32(p,CENTERY);centerz=K.f32(p,CENTERZ)
    sy=K.sine(yaw);cyaw=K.cosine(yaw);sp=K.sine(pitch);cp=K.cosine(pitch)
    if K.i32(p,PLANE_COLOR)>=0
        unit=K.minf(w,h)*0.35f0*zoom
        ox,oy,_=camera_point(-centerx,-centery,-centerz,sy,cyaw,sp,cp)
        midx=x+w/2f0+ox*unit;midy=y+h/2f0-oy*unit
        ax=midx-unit;ay=midy+unit;bx=midx+unit;by=ay
        cx=bx;cy=midy-unit;dx=ax;dy=cy
        K.emit!(p,ax,ay,bx,by,1f0,x,y,w,h,1f0,0f0,0f0,1f0,0f0);K.emit!(p,bx,by,cx,cy,1f0,x,y,w,h,1f0,0f0,0f0,1f0,0f0)
        K.emit!(p,cx,cy,dx,dy,1f0,x,y,w,h,1f0,0f0,0f0,1f0,0f0);K.emit!(p,dx,dy,ax,ay,1f0,x,y,w,h,1f0,0f0,0f0,1f0,0f0)
        batch!(p,Int32(0),K.i32(p,PLANE_COLOR),Int32(255),Int32(0))
    end
    # Perspective denominator is at least 0.1 for visible geometry.
    near=-2.5f0/0.35f0
    prevx=0f0;prevy=0f0;prevz=0f0
    visible = Int32(0)
    for i in Int32(0):count
        at = POINTS+i*POINT_STRIDE
        done = i == count
        flags = done ? Int32(1) : K.i32(p,at+Int32(20))
        startpoint = isodd(flags) || i == 0
        color = done ? active_color : K.i32(p,at+Int32(12))
        material = flags >>> 1
        width = done ? active_width : K.f32(p,at+Int32(16))
        changed_material = color != active_color || material != active_material
        if startpoint || changed_material || width != active_width || prevz < near
            stroke_mesh!(p,visible,active_width,x,y,w,h)
            visible = Int32(0)
        end
        done && break
        if changed_material
            active_color>=0 && batch!(p,batch_start,active_color,active_material & Int32(255),active_material>>>8)
            active_color=color;active_material=material;batch_start=K.i32(p,K.USED)
        end
        active_width = width
        px, py, pz = K.f32(p,at), K.f32(p,at+Int32(4)), K.f32(p,at+Int32(8))
        xx,yy,zz=camera_point(px-centerx,py-centery,pz-centerz,sy,cyaw,sp,cp)
        if startpoint
            if zz >= near
                sx, sy0 = screen_point(xx*zoom,yy*zoom,zz,x,y,w,h)
                visible = append_projected!(p,visible,sx,sy0)
            end
        elseif prevz>=near || zz>=near
            ax=prevx;ay=prevy;az=prevz;bx=xx;by=yy;bz=zz
            if az<near
                t=(near-az)/(bz-az);ax+=t*(bx-ax);ay+=t*(by-ay);az=near
            elseif bz<near
                t=(near-bz)/(az-bz);bx+=t*(ax-bx);by+=t*(ay-by);bz=near
            end
            sx,sy0=screen_point(ax*zoom,ay*zoom,az,x,y,w,h)
            tx,ty=screen_point(bx*zoom,by*zoom,bz,x,y,w,h)
            if visible == 0
                visible = append_projected!(p,visible,sx,sy0)
            end
            visible = append_projected!(p,visible,tx,ty)
            radius = width*0.5f0
            if max(sx,tx)+radius >= x && min(sx,tx)-radius <= x+w &&
               max(sy0,ty)+radius >= y && min(sy0,ty)-radius <= y+h
                K.i32!(p,K.LINES,K.i32(p,K.LINES)+Int32(1))
            end
        end
        prevx=xx;prevy=yy;prevz=zz
    end
    active_color>=0 && batch!(p,batch_start,active_color,active_material & Int32(255),active_material>>>8)
    return K.i32(p,BATCH_COUNT)
end
"""Set the brush control origin, available width and logical UI scale."""
@inline function paint_ui_layout(p::Ptr{UInt8},x::Float32,y::Float32,w::Float32,s::Float32)::Nothing
    init!(p);K.f32!(p,UI_X,x);K.f32!(p,UI_Y,y);K.f32!(p,UI_W,K.maxf(1f0,w));K.f32!(p,UI_SCALE,K.maxf(0.1f0,s));return nothing
end
@inline function ui_bounds(p::Ptr{UInt8},id::Int32)
    x=K.f32(p,UI_X);y=K.f32(p,UI_Y);w=K.f32(p,UI_W);s=K.f32(p,UI_SCALE);narrow=w<410f0*s
    swatchx=x+K.maxf(0f0,w-26f0*s);tracky=y+(narrow ? 27f0*s : 0f0);trackx=x+(narrow ? 0f0 : 190f0*s)
    trackw=K.maxf(1f0,swatchx-trackx-8f0*s)
    if id==1
        return (x,y,110f0*s,24f0*s)
    elseif id==2
        return (x+118f0*s,y,60f0*s,24f0*s)
    elseif id==3
        return (trackx,tracky,trackw,24f0*s)
    elseif id==4
        return (swatchx,tracky,24f0*s,24f0*s)
    elseif id>=5 && id<=7 && K.i32(p,UI_OPEN)!=0
        pw=K.minf(200f0*s,w);px=x+w-pw;py=tracky+29f0*s
        return (px+32f0*s,py+Float32(id-Int32(5))*22f0*s,K.maxf(1f0,pw-40f0*s),20f0*s)
    elseif id==8 && K.i32(p,UI_OPEN)!=0
        pw=K.minf(200f0*s,w)
        return (x+w-pw,tracky+27f0*s,pw,70f0*s)
    end
    return (0f0,0f0,0f0,0f0)
end
"""Read one control rectangle (IDs 1 mode, 2 clear, 3 width, 4 swatch, 5–7 RGB and 8 picker panel; fields x/y/w/h are 0–3)."""
@inline function paint_ui_rect(p::Ptr{UInt8},id::Int32,field::Int32)::Float64
    init!(p);x,y,w,h=ui_bounds(p,id)
    return field==0 ? Float64(x) : field==1 ? Float64(y) : field==2 ? Float64(w) : field==3 ? Float64(h) : 0.0
end
"""Height reserved by the collapsed control row, excluding the overlay picker."""
@inline function paint_ui_height(p::Ptr{UInt8})::Float64
    init!(p);return Float64((K.f32(p,UI_W)<410f0*K.f32(p,UI_SCALE) ? 51f0 : 24f0)*K.f32(p,UI_SCALE))
end
@inline function hit_ui(p::Ptr{UInt8},id::Int32,x::Float32,y::Float32)::Bool
    a,b,w,h=ui_bounds(p,id);return w>0f0 && h>0f0 && x>=a && x<a+w && y>=b && y<b+h
end
@inline function ui_channel!(p::Ptr{UInt8},id::Int32,value::Int32)
    shift=(Int32(7)-id)*Int32(8);color=K.i32(p,COLOR);mask=Int32(255)<<shift
    K.i32!(p,COLOR,(color & ~mask) | (clamp(value,Int32(0),Int32(255))<<shift));return nothing
end
@inline function ui_track!(p::Ptr{UInt8},id::Int32,x::Float32)
    left,_,width,_=ui_bounds(p,id)
    if id==3
        s=K.f32(p,UI_SCALE);left+=51f0*s;width=K.maxf(1f0,width-100f0*s)
    end
    fraction=K.minf(1f0,K.maxf(0f0,(x-left)/K.maxf(1f0,width)))
    if id==3
        K.f32!(p,WIDTH,floor((0.5f0+fraction*29.5f0)*2f0+0.5f0)/2f0)
    elseif id>=5 && id<=7
        ui_channel!(p,id,Base.unsafe_trunc(Int32,fraction*255f0+0.5f0))
    end
    return nothing
end
"""Handle raw pointer phases 0/1/2/3 (down/move/up/cancel); returns 0 ignored, 1 captured, 2 changed."""
function paint_ui_pointer(p::Ptr{UInt8},phase::Int32,x::Float32,y::Float32)::Int32
    init!(p);captured=K.i32(p,UI_CAPTURE)
    if phase==0
        captured=Int32(0)
        for id in Int32(5):Int32(7)
            hit_ui(p,id,x,y) && (captured=id)
        end
        if captured==0
            for id in Int32(1):Int32(4)
                hit_ui(p,id,x,y) && (captured=id)
            end
        end
        if captured==0
            if K.i32(p,UI_OPEN)!=0
                hit_ui(p,Int32(8),x,y) && return Int32(1)
                K.i32!(p,UI_OPEN,Int32(0));K.i32!(p,UI_FOCUS,Int32(4));return Int32(2)
            end
            return Int32(0)
        end
        K.i32!(p,UI_CAPTURE,captured);K.i32!(p,UI_FOCUS,captured);K.f32!(p,UI_SAVED_WIDTH,K.f32(p,WIDTH));K.i32!(p,UI_SAVED_COLOR,K.i32(p,COLOR))
        if captured==3 || captured>=5
            ui_track!(p,captured,x);return Int32(2)
        end
        return Int32(1)
    elseif captured==0
        return Int32(0)
    elseif phase==3
        K.f32!(p,WIDTH,K.f32(p,UI_SAVED_WIDTH));K.i32!(p,COLOR,K.i32(p,UI_SAVED_COLOR));K.i32!(p,UI_CAPTURE,Int32(0));return Int32(2)
    elseif phase==1 || phase==2
        if captured==3 || captured>=5
            ui_track!(p,captured,x)
        elseif phase==2 && hit_ui(p,captured,x,y)
            if captured==1
                K.i32!(p,MODE,K.i32(p,MODE)==0 ? Int32(1) : Int32(0))
            elseif captured==2
                paint_clear(p)
            elseif captured==4
                K.i32!(p,UI_OPEN,K.i32(p,UI_OPEN)==0 ? Int32(1) : Int32(0))
            end
        end
        phase==2 && K.i32!(p,UI_CAPTURE,Int32(0))
        return Int32(2)
    end
    return Int32(1)
end
"""Apply Enter/Space or arrow/Home/End keys to a focused brush control."""
function paint_ui_key(p::Ptr{UInt8},id::Int32,key::Int32)::Int32
    init!(p)
    if id==0
        id=K.i32(p,UI_FOCUS)
    elseif 1<=id<=7
        K.i32!(p,UI_FOCUS,id)
    end
    if key==27 && K.i32(p,UI_OPEN)!=0
        K.i32!(p,UI_OPEN,Int32(0));K.i32!(p,UI_FOCUS,Int32(4));return Int32(1)
    elseif (key==13 || key==32) && id>=1 && id<=4 && id!=3
        if id==1
            K.i32!(p,MODE,K.i32(p,MODE)==0 ? Int32(1) : Int32(0))
        elseif id==2
            paint_clear(p)
        else
            K.i32!(p,UI_OPEN,K.i32(p,UI_OPEN)==0 ? Int32(1) : Int32(0))
        end
        return Int32(1)
    elseif (id==3 || (id>=5 && id<=7 && K.i32(p,UI_OPEN)!=0)) && (key==35 || key==36 || key==37 || key==39)
        if id==3
            width=key==36 ? 0.5f0 : key==35 ? 30f0 : K.f32(p,WIDTH)+(key==37 ? -0.5f0 : 0.5f0)
            K.f32!(p,WIDTH,K.minf(30f0,K.maxf(0.5f0,width)))
        else
            shift=(Int32(7)-id)*Int32(8);v=(K.i32(p,COLOR)>>shift)&Int32(255)
            ui_channel!(p,id,key==36 ? Int32(0) : key==35 ? Int32(255) : v+(key==37 ? Int32(-1) : Int32(1)))
        end
        return Int32(1)
    end
    return Int32(0)
end
end
