# Retained interaction state. All storage is relative to the supplied linear-memory
# pointer, so the same code runs in native Julia and in the standalone Wasm instance.
module InteractionStoreKernel
const P = Ptr{UInt8}
const WB = 128
const CB = 20608
const STRIDE = 160
@inline i32(p::P,o::Integer) = unsafe_load(Ptr{Int32}(p+o))
@inline f64(p::P,o::Integer) = unsafe_load(Ptr{Float64}(p+o))
@inline si(p::P,o::Integer,v::Int32) = (unsafe_store!(Ptr{Int32}(p+o),v); nothing)
@inline sf(p::P,o::Integer,v::Float64) = (unsafe_store!(Ptr{Float64}(p+o),v); nothing)
# Header offsets: epoch, hit, focus, capture, input, and high-water marks.
@inline function epoch(p::P)
    e=i32(p,0)
    if e==0
        si(p,0,Int32(1)); return Int32(1)
    end
    e
end
@inline function record(p::P,base::Int,limit::Int,high::Int,w::Int32,id::Int32,create::Bool)
    (id==0 || (base==CB && w==0)) && return 0
    n=Int(i32(p,high)); free=0
    for j in 0:n-1
        q=base+j*STRIDE; k=i32(p,q)
        if k==id && (base==WB || i32(p,q+4)==w); return q; end
        if k==0 && free==0; free=q; end
    end
    if create
        if free==0 && n<limit
            free=base+n*STRIDE; si(p,high,unsafe_trunc(Int32,n+1))
        end
        if free!=0
            si(p,free,id); base==CB && si(p,free+4,w)
        end
        return free
    end
    0
end
@inline window(p::P,w::Int32,c::Bool=false)=record(p,WB,128,88,Int32(0),w,c)
@inline control(p::P,w::Int32,c::Int32,create::Bool=false)=record(p,CB,2048,92,w,c,create)
@inline function clear_record(p::P,q::Int)
    for j in 0:19; unsafe_store!(Ptr{UInt64}(p+q+8*j),UInt64(0)); end
end
@inline function inside(p::P,q::Int,x::Float64,y::Float64)
    a=f64(p,q); b=f64(p,q+8)
    x>=a && y>=b && x<a+f64(p,q+16) && y<b+f64(p,q+24)
end
@inline function frame_begin(p::P)::Int32
    e=epoch(p)+Int32(1); e==0 && (e=Int32(1)); si(p,0,e); e
end
@inline frame_end(p::P)::Nothing = nothing
@inline function window_put(p::P,id::Int32,z::Int32,x::Float64,y::Float64,w::Float64,h::Float64,flags::Int32)::Int32
    (w<0 || h<0) && return 0
    q=window(p,id,true); q==0 && return 0
    si(p,q+4,z); si(p,q+8,flags); si(p,q+12,epoch(p))
    sf(p,q+16,x); sf(p,q+24,y); sf(p,q+32,w); sf(p,q+40,h); 1
end
@inline function control_put(p::P,wid::Int32,id::Int32,z::Int32,x::Float64,y::Float64,w::Float64,h::Float64,kind::Int32,flags::Int32)::Int32
    (window(p,wid)==0 || w<0 || h<0) && return 0
    q=control(p,wid,id,true); q==0 && return 0
    si(p,q+8,z); si(p,q+12,kind); si(p,q+16,flags); si(p,q+20,epoch(p))
    sf(p,q+24,x); sf(p,q+32,y); sf(p,q+40,w); sf(p,q+48,h); 1
end
@inline function hit(p::P,x::Float64,y::Float64)::Int32
    si(p,4,Int32(0)); si(p,8,Int32(0)); e=epoch(p); found=false; best=Int32(0)
    for j in 0:Int(i32(p,88))-1
        q=WB+j*STRIDE; z=i32(p,q+4)
        if i32(p,q)!=0 && i32(p,q+12)==e && i32(p,q+8)&1!=0 && inside(p,q+16,x,y) && (!found || z>=best)
            found=true; best=z; si(p,4,i32(p,q))
        end
    end
    wid=i32(p,4); wid==0 && return 0
    found=false
    for j in 0:Int(i32(p,92))-1
        q=CB+j*STRIDE; z=i32(p,q+8)
        if i32(p,q+4)==wid && i32(p,q+20)==e && i32(p,q+16)&1!=0 && inside(p,q+24,x,y) && (!found || z>=best)
            found=true; best=z; si(p,8,i32(p,q))
        end
    end
    i32(p,8)
end
@inline hit_window(p::P)::Int32=i32(p,4)
@inline focus_window(p::P)::Int32=i32(p,12)
@inline focus_control(p::P)::Int32=i32(p,16)
@inline function focus_set(p::P,w::Int32,c::Int32)::Int32
    if w==0 || c==0; si(p,12,Int32(0));si(p,16,Int32(0));return 1;end
    control(p,w,c)==0 && return 0
    si(p,12,w);si(p,16,c);1
end
@inline function focus_move(p::P,w::Int32,d::Int32)::Int32
    prior=i32(p,12)==w ? control(p,w,i32(p,16)) : 0
    current=prior==0 ? Int32(0) : i32(p,prior+8); chosen=Int32(0);best=Int32(0); e=epoch(p)
    for j in 0:Int(i32(p,92))-1
        q=CB+j*STRIDE; z=i32(p,q+8)
        if i32(p,q+4)==w && i32(p,q+20)==e && i32(p,q+16)&1!=0 && (prior==0 || (d>0 ? z>current : z<current)) && (chosen==0 || (d>0 ? z<best : z>best))
            chosen=i32(p,q);best=z
        end
    end
    si(p,12,chosen==0 ? Int32(0) : w);si(p,16,chosen);chosen
end
@inline function prop(p::P,w::Int32,c::Int32,slot::Int32,offset::Int,scale::Int)
    (slot<0 || slot>=8) && return 0
    q=c==0 ? window(p,w) : control(p,w,c)
    q==0 ? 0 : q+offset+Int(slot)*scale
end
@inline function get_i32(p::P,w::Int32,c::Int32,s::Int32)::Int32
    q=prop(p,w,c,s,64,4);q==0 ? Int32(0) : i32(p,q)
end
@inline function set_i32(p::P,w::Int32,c::Int32,s::Int32,v::Int32)::Int32
    q=prop(p,w,c,s,64,4);q==0 && return 0;si(p,q,v);1
end
@inline function get_f64(p::P,w::Int32,c::Int32,s::Int32)::Float64
    q=prop(p,w,c,s,96,8);q==0 ? 0.0 : f64(p,q)
end
@inline function set_f64(p::P,w::Int32,c::Int32,s::Int32,v::Float64)::Int32
    q=prop(p,w,c,s,96,8);q==0 && return 0;sf(p,q,v);1
end
@inline function toggle(p::P,w::Int32,c::Int32)::Int32
    q=control(p,w,c); v=window(p,w); (q==0 || v==0) && return 0; e=epoch(p)
    if i32(p,q+12)==1 && i32(p,q+20)==e && i32(p,q+16)&1!=0 && i32(p,v+12)==e && i32(p,v+8)&1!=0
        si(p,q+64,Int32(i32(p,q+64)==0));return 1
    end
    0
end
@inline function pointer(p::P,phase::Int32,id::Int32,x::Float64,y::Float64,buttons::Int32,mods::Int32)::Int32
    si(p,32,phase);si(p,36,id);sf(p,64,x);sf(p,72,y);si(p,40,buttons);si(p,44,mods);hit(p,x,y)
    if phase==1 && buttons&1!=0 && i32(p,24)==0
        si(p,28,id);si(p,20,i32(p,4));si(p,24,i32(p,8));si(p,12,i32(p,4));si(p,16,i32(p,8))
    end
    changed=Int32(0)
    if i32(p,24)!=0 && id==i32(p,28) && (phase==3 || phase==4)
        if phase==3 && i32(p,20)==i32(p,4) && i32(p,24)==i32(p,8);changed=toggle(p,i32(p,20),i32(p,24));end
        si(p,20,Int32(0));si(p,24,Int32(0));si(p,28,Int32(0))
    end
    changed
end
@inline function key(p::P,phase::Int32,code::Int32,mods::Int32)::Int32
    si(p,48,phase);si(p,52,code);si(p,56,mods)
    if code==32
        phase==2 && si(p,60,Int32(0))
        if phase==1 && i32(p,60)==0;si(p,60,Int32(1));return toggle(p,i32(p,12),i32(p,16));end
    end
    0
end
@inline function control_forget(p::P,w::Int32,c::Int32)::Int32
    q=control(p,w,c);q==0 && return 0;clear_record(p,q)
    if i32(p,12)==w && i32(p,16)==c;si(p,12,Int32(0));si(p,16,Int32(0));end
    if i32(p,20)==w && i32(p,24)==c;si(p,20,Int32(0));si(p,24,Int32(0));si(p,28,Int32(0));end
    1
end
@inline function window_forget(p::P,w::Int32)::Int32
    q=window(p,w);q==0 && return 0;clear_record(p,q)
    for j in 0:Int(i32(p,92))-1
        q=CB+j*STRIDE; i32(p,q+4)==w && clear_record(p,q)
    end
    if i32(p,12)==w;si(p,12,Int32(0));si(p,16,Int32(0));end
    if i32(p,20)==w;si(p,20,Int32(0));si(p,24,Int32(0));si(p,28,Int32(0));end
    1
end
@inline function event_i32(p::P,field::Int32)::Int32
    field<0 || field>6 ? Int32(0) : i32(p,32+4*Int(field))
end
@inline event_f64(p::P,field::Int32)::Float64=f64(p,field==0 ? 64 : 72)
end
