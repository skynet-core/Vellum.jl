"""Embind adapter for the Julia window reducer.

Geometry, flags, stacking, focus and gesture capture are stored in the shared
Wasm workspace. Window descriptor objects retain their original body and label
references; their mutable window properties are accessors into that workspace.
"""
module PortableWindowManager
using ..BrowserWire
include("portable_windows.jl")

const WINDOW_ARENA_OFFSET = 13_550_000
const WINDOW_ARENA_BYTES = 8 * (PORTABLE_WINDOW_HEADER + PORTABLE_WINDOW_LIMIT * PORTABLE_WINDOW_STRIDE)
# Header slots 19 and 20 in the fixed arena hold the separately allocated
# record-buffer address and capacity. The allocation is reused on rebuilds.
@inline wminline() = Ptr{Float64}(UInt(reinterpret(UInt32,workspace())) + UInt(WINDOW_ARENA_OFFSET))
@inline function wmstate()
    fixed=wminline(); address=pw_load(fixed,19)
    address==0 ? fixed : Ptr{Float64}(UInt(Base.unsafe_trunc(UInt32,address)))
end
@inline function object()
    c=global_handle(Val(:Object)); o=BrowserWire.invoke(c); release(c); o
end
@inline function array()
    c=global_handle(Val(:Array)); o=BrowserWire.invoke(c); release(c); o
end
@inline function setnum(o::Int32,k::Val,x::Float64)
    h=number(x); setprop(o,k,h); release(h); nothing
end
@inline function boolean(x::Bool)
    c=global_handle(Val(:Boolean)); n=number(x ? 1.0 : 0.0); h=BrowserWire.invoke(c,n); release(c); release(n); h
end
@inline function index(a::Int32,i::Int32)
    n=number(Float64(i)); h=call_handle(a,Val(:at),n); release(n); h
end
@inline function push(a::Int32,v::Int32)
    release(call_handle(a,Val(:push),v)); nothing
end
@inline function bound(name::Val,a::Int32)
    f=module_handle(name); u=global_handle(Val(:undefined)); h=call_handle(f,Val(:bind),u,a); release(f); release(u); h
end
@inline function bound2(name::Val,a::Int32,b::Int32)
    f=module_handle(name); u=global_handle(Val(:undefined)); h=call_handle(f,Val(:bind),u,a,b); release(f); release(u); h
end
@inline function method!(o::Int32,key::Val,name::Val)
    h=bound(name,o); setprop(o,key,h); release(h); nothing
end
@inline function defaultnum(o::Int32,key::Symbol,default::Float64)
    x=num(o,key); isfinite(x) ? x : default
end
@inline function accessor!(o::Int32,key::Val,id::Int32,slot::Int32,isflag::Bool)
    desc=object(); one=number(1.0); setprop(desc,Val(:enumerable),one); setprop(desc,Val(:configurable),one); release(one)
    i=number(Float64(id)); s=number(Float64(slot))
    getter=bound2(isflag ? Val(:wmFlagGet) : Val(:wmNumGet),i,s)
    setter=bound2(isflag ? Val(:wmFlagSet) : Val(:wmNumSet),i,s)
    setprop(desc,Val(:get),getter); setprop(desc,Val(:set),setter)
    c=global_handle(Val(:Object)); k=str(key); release(call_handle(c,Val(:defineProperty),o,k,desc))
    release(k); release(c); release(getter); release(setter); release(i); release(s); release(desc); nothing
end
@inline validid(id::Int32) = id>=1 && id<=pw_int(pw_load(wmstate(),4))
@inline validslot(slot::Int32) = slot==2 || slot==3 || slot==4 || slot==5 || slot==6 || slot==8 || slot==9 || slot==10 || slot==11
@inline validbit(bit::Int32) = bit==1 || bit==2 || bit==4 || bit==8 || bit==16 || bit==32
function wmNumGet(id::Int32,slot::Int32)::Float64
    validid(id) && validslot(slot) ? pw_load(wmstate(),pw_base(id)+slot) : NaN
end
function wmNumSet(id::Int32,slot::Int32,v::Float64)::Int32
    validid(id) && validslot(slot) && isfinite(v) && pw_store!(wmstate(),pw_base(id)+slot,v)
    return Int32(0)
end
function wmFlagGet(id::Int32,bit::Int32)::Int32
    boolean(validid(id) && validbit(bit) && (pw_flags(wmstate(),pw_base(id)) & bit)!=0)
end
function wmFlagSet(id::Int32,bit::Int32,v::Float64)::Int32
    if validid(id) && validbit(bit) && isfinite(v)
        p=wmstate(); b=pw_base(id); f=pw_flags(p,b); pw_store!(p,b+7,v!=0 ? f|bit : f&~bit)
    end
    return Int32(0)
end
@inline function record!(spec::Int32,id::Int32)
    p=wmstate(); b=pw_base(id); pw_store!(p,b+1,id)
    pw_store!(p,b+2,defaultnum(spec,:x,0.0)); pw_store!(p,b+3,defaultnum(spec,:y,0.0))
    pw_store!(p,b+4,defaultnum(spec,:w,100.0)); pw_store!(p,b+5,defaultnum(spec,:h,100.0)); pw_store!(p,b+6,id)
    f=Int32(0)
    defaultnum(spec,:open,1.0)!=0 && (f |= Int32(1))
    defaultnum(spec,:collapsed,0.0)!=0 && (f |= Int32(2))
    defaultnum(spec,:closable,1.0)!=0 && (f |= Int32(4))
    defaultnum(spec,:collapsible,1.0)!=0 && (f |= Int32(8))
    defaultnum(spec,:resizable,1.0)!=0 && (f |= Int32(16))
    defaultnum(spec,:movable,1.0)!=0 && (f |= Int32(32))
    pw_store!(p,b+7,f); pw_store!(p,b+8,defaultnum(spec,:titleHeight,28.0)); pw_store!(p,b+9,defaultnum(spec,:resizeSize,14.0))
    pw_store!(p,b+10,defaultnum(spec,:minWidth,96.0)); pw_store!(p,b+11,defaultnum(spec,:minHeight,48.0)); nothing
end
@inline function install!(w::Int32,id::Int32)
    accessor!(w,Val(:x),id,Int32(2),false); accessor!(w,Val(:y),id,Int32(3),false)
    accessor!(w,Val(:w),id,Int32(4),false); accessor!(w,Val(:h),id,Int32(5),false)
    accessor!(w,Val(:z),id,Int32(6),false); accessor!(w,Val(:titleHeight),id,Int32(8),false)
    accessor!(w,Val(:resizeSize),id,Int32(9),false); accessor!(w,Val(:minWidth),id,Int32(10),false); accessor!(w,Val(:minHeight),id,Int32(11),false)
    accessor!(w,Val(:open),id,Int32(1),true); accessor!(w,Val(:collapsed),id,Int32(2),true)
    accessor!(w,Val(:closable),id,Int32(4),true); accessor!(w,Val(:collapsible),id,Int32(8),true)
    accessor!(w,Val(:resizable),id,Int32(16),true); accessor!(w,Val(:movable),id,Int32(32),true)
    setnum(w,Val(:interactionId),Float64(id)); nothing
end
function wmCreate(specs::Int32,onchange::Int32)::Int32
    count=num(specs,:length)
    # The record stride and allocator use signed 32-bit byte counts; actual
    # limits are determined by available browser Wasm memory.
    if !isfinite(count) || count<0 || count>16777213.0 || count!=floor(count)
        c=global_handle(Val(:Error)); message=str(Val(Symbol("Invalid window count")))
        err=BrowserWire.invoke(c,message); BrowserWire.foreign(Val(:_emval_throw),Int32,err)
        release(err); release(message); release(c); return Int32(0)
    end
    n=Base.unsafe_trunc(Int32,count); fixed=wminline(); existing=pw_load(fixed,19)
    capacity=existing==0 ? Int32(PORTABLE_WINDOW_LIMIT) : pw_int(pw_load(fixed,20))
    if n>capacity
        bytes=(Int32(PORTABLE_WINDOW_HEADER)+n*Int32(PORTABLE_WINDOW_STRIDE))*Int32(8)
        old=existing==0 ? Int32(0) : reinterpret(Int32,Base.unsafe_trunc(UInt32,existing))
        address=BrowserWire.foreign(Val(:wire_resize_slots),Int32,old,bytes)
        if address==0
            c=global_handle(Val(:Error)); message=str(Val(Symbol("Unable to allocate window records")))
            err=BrowserWire.invoke(c,message); BrowserWire.foreign(Val(:_emval_throw),Int32,err)
            release(err); release(message); release(c); return Int32(0)
        end
        pw_store!(fixed,19,Float64(reinterpret(UInt32,address))); pw_store!(fixed,20,n)
    end
    reset_overlay_focus!(n)
    p=wmstate(); i=Int32(1); total=Int32(PORTABLE_WINDOW_HEADER)+n*Int32(PORTABLE_WINDOW_STRIDE)
    while i<=total
        # The inline buffer also contains its own allocation metadata.
        if p!=fixed || (i!=19 && i!=20); pw_store!(p,i,0.0); end
        i+=Int32(1)
    end
    pw_store!(p,4,n); m=object(); wins=array(); order=array(); declared=array()
    reflect=global_handle(Val(:Reflect)); constructor=global_handle(Val(:Map)); args=array()
    keyids=call_handle(reflect,Val(:construct),constructor,args)
    release(args); release(constructor); release(reflect)
    i=Int32(1)
    while i<=n
        spec=index(specs,i-Int32(1)); record!(spec,i)
        w=object(); c=global_handle(Val(:Object)); release(call_handle(c,Val(:assign),w,spec)); release(c)
        install!(w,i); push(wins,w); push(declared,w); key=handle(w,Val(:key)); push(order,key)
        id=number(Float64(i)); release(call_handle(keyids,Val(:set),key,id)); release(id)
        release(key); release(w); release(spec); i+=Int32(1)
    end
    setprop(m,Val(:windows),wins); setprop(m,Val(:pickerOrder),order); setprop(m,Val(:_declared),declared); setprop(m,Val(:_onChange),onchange)
    method!(m,Val(:get),Val(:wmGet)); method!(m,Val(:top),Val(:wmTop)); method!(m,Val(:parts),Val(:wmParts)); method!(m,Val(:hit),Val(:wmHit))
    method!(m,Val(:visibleHeight),Val(:wmVisibleHeight)); method!(m,Val(:open),Val(:wmOpen)); method!(m,Val(:close),Val(:wmClose))
    method!(m,Val(:raise),Val(:wmRaise)); method!(m,Val(:collapse),Val(:wmCollapse)); method!(m,Val(:resize),Val(:wmResize)); method!(m,Val(:pointer),Val(:wmPointer)); method!(m,Val(:revision),Val(:wmRevision))
    moduleobj=global_handle(Val(:Module)); setprop(moduleobj,Val(:_vellumWindowManager),m); release(moduleobj)
    setprop(m,Val(:_keyIds),keyids); release(keyids)
    release(wins); release(order); release(declared); return m
end
@inline function findid(m::Int32,key::Int32)::Int32
    keys=handle(m,Val(:_keyIds)); id=call_handle(keys,Val(:get),key)
    value=valueof(id); release(id); release(keys)
    return isfinite(value) ? Base.unsafe_trunc(Int32,value) : Int32(0)
end
@inline function window(m::Int32,id::Int32)
    if id==0; return global_handle(Val(:undefined)); end
    a=handle(m,Val(:_declared)); w=index(a,id-Int32(1)); release(a); w
end
function wmGet(m::Int32,key::Int32)::Int32
    window(m,findid(m,key))
end
@inline function top_id(p)::Int32
    n=pw_int(pw_load(p,4)); i=Int32(1); best=Int32(0); z=-Inf
    while i<=n
        b=pw_base(i); if (pw_flags(p,b)&1)!=0 && pw_load(p,b+6)>=z; z=pw_load(p,b+6); best=i; end; i+=Int32(1)
    end
    return best
end
function wmTop(m::Int32)::Int32
    window(m,top_id(wmstate()))
end
function wmCompare(a::Int32,b::Int32)::Float64
    p=wmstate(); i=pw_int(num(a,:interactionId)); j=pw_int(num(b,:interactionId)); pw_load(p,pw_base(i)+6)-pw_load(p,pw_base(j)+6)
end
@inline function changed!(m::Int32,changed::Bool)::Int32
    if changed
        a=handle(m,Val(:windows)); cmp=module_handle(Val(:wmCompare)); release(call_handle(a,Val(:sort),cmp)); release(cmp); release(a)
        cb=handle(m,Val(:_onChange)); release(BrowserWire.invoke(cb)); release(cb)
    end
    boolean(changed)
end
function wmVisibleHeight(m::Int32,w::Int32)::Float64
    p=wmstate(); b=pw_base(pw_int(num(w,:interactionId))); pw_visible_h(p,b,pw_flags(p,b))
end
wmRevision(m::Int32)::Float64=pw_load(wmstate(),16)
@inline function rect!(result::Int32,key::Val,x::Float64,y::Float64,w::Float64,h::Float64)
    r=object(); setnum(r,Val(:x),x); setnum(r,Val(:y),y); setnum(r,Val(:w),w); setnum(r,Val(:h),h); setprop(result,key,r); release(r); nothing
end
function wmParts(m::Int32,w::Int32)::Int32
    p=wmstate(); b=pw_base(pw_int(num(w,:interactionId))); f=pw_flags(p,b)
    x=pw_load(p,b+2); y=pw_load(p,b+3); width=pw_load(p,b+4); height=pw_load(p,b+5); h=min(height,pw_load(p,b+8))
    cap=min(h,width/(((f&4)!=0 && (f&8)!=0) ? 2.0 : 1.0)); left=(f&8)!=0 ? cap : 0.0; right=(f&4)!=0 ? cap : 0.0
    corner=pw_load(p,21);side=pw_load(p,22)
    size=min(corner>0 ? corner : pw_load(p,b+9),width/2,height/2); edge=(f&16)!=0 && (f&2)==0 ? min(side>0 ? side : 6.0,size) : 0.0
    r=object(); rect!(r,Val(:title),x+left,y+edge,width-left-right,max(0.0,h-edge))
    (f&4)!=0 && rect!(r,Val(:close),x+width-right,y+edge,right,max(0.0,h-edge))
    (f&8)!=0 && rect!(r,Val(:collapse),x,y+edge,left,max(0.0,h-edge))
    if edge>0
        rect!(r,Val(Symbol("resize-nw")),x,y,size,edge); rect!(r,Val(Symbol("resize-n")),x+size,y,max(0.0,width-2size),edge)
        rect!(r,Val(Symbol("resize-ne")),x+width-size,y,size,edge); rect!(r,Val(Symbol("resize-w")),x,y+h,edge,max(0.0,height-h-size))
        rect!(r,Val(Symbol("resize-e")),x+width-edge,y+h,edge,max(0.0,height-h-size)); rect!(r,Val(Symbol("resize-sw")),x,y+height-size,size,size)
        rect!(r,Val(Symbol("resize-s")),x+size,y+height-edge,max(0.0,width-2size),edge); rect!(r,Val(:resize),x+width-size,y+height-size,size,size)
    end
    r
end
@inline function partname(part::Int32)
    part==1 ? str(Val(:title)) : part==2 ? str(Val(:close)) : part==3 ? str(Val(:collapse)) : part==4 ? str(Val(Symbol("resize-nw"))) : part==5 ? str(Val(Symbol("resize-n"))) : part==6 ? str(Val(Symbol("resize-ne"))) : part==7 ? str(Val(Symbol("resize-w"))) : part==8 ? str(Val(Symbol("resize-e"))) : part==9 ? str(Val(Symbol("resize-sw"))) : part==10 ? str(Val(Symbol("resize-s"))) : part==11 ? str(Val(:resize)) : str(Val(:content))
end
function wmHit(m::Int32,x::Float64,y::Float64)::Int32
    p=wmstate(); i=portable_window_hit(p,x,y); i==0 && return global_handle(Val(:undefined))
    h=object(); w=window(m,i); part=partname(portable_window_part(p,i,x,y)); setprop(h,Val(:window),w); setprop(h,Val(:part),part); release(w); release(part); h
end
@inline function command(m::Int32,key::Int32,op::Int32)::Int32
    id=findid(m,key); changed=portable_window_command!(wmstate(),id,op)!=0; changed!(m,changed)
end
wmOpen(m::Int32,key::Int32)::Int32=command(m,key,Int32(1))
wmClose(m::Int32,key::Int32)::Int32=command(m,key,Int32(2))
wmRaise(m::Int32,key::Int32)::Int32=command(m,key,Int32(5))
function wmCollapse(m::Int32,key::Int32)::Int32
    id=findid(m,key); id==0 && return boolean(false)
    f=pw_flags(wmstate(),pw_base(id)); collapse=(f&2)==0
    changed!(m,portable_window_command!(wmstate(),id,collapse ? Int32(3) : Int32(4))!=0)
end
function wmResize(m::Int32,width::Float64,height::Float64,inset::Float64)::Int32
    ok=isfinite(width)&&isfinite(height); inset=isfinite(inset) ? inset : 0.0
    changed!(m,ok && portable_window_viewport!(wmstate(),width,height,inset)!=0)
end
"""Keyboard chrome navigation on the canvas: Tab cycles title, collapse and
close of the focused/topmost open window; Enter/Space activates the focused
control. Escape clears chrome focus. A zero return passes the key to the host.
"""
function wmChromeKey(m::Int32,code::Int32,shift::Int32)::Int32
    p=wmstate(); count=pw_int(pw_load(p,4)); id=pw_int(pw_load(p,17)); part=pw_int(pw_load(p,18))
    if id<1 || id>count || (pw_flags(p,pw_base(id))&1)==0
        id=Int32(0); part=Int32(0); i=Int32(1); z=-Inf
        while i<=count
            b=pw_base(i)
            if (pw_flags(p,b)&1)!=0 && pw_load(p,b+6)>=z
                z=pw_load(p,b+6); id=i
            end
            i+=Int32(1)
        end
    end
    id==0 && return Int32(0)
    b=pw_base(id); flags=pw_flags(p,b)
    if code==9
        next=part+(shift!=0 ? Int32(-1) : Int32(1))
        if shift!=0 && part==0; next=Int32(3); end
        while next>=1 && next<=3 && ((next==2 && (flags&8)==0) || (next==3 && (flags&4)==0))
            next+=shift!=0 ? Int32(-1) : Int32(1)
        end
        if next<1 || next>3
            pw_store!(p,17,0.0); pw_store!(p,18,0.0); return Int32(0)
        end
        pw_store!(p,17,id); pw_store!(p,18,next); release(changed!(m,true)); return Int32(1)
    elseif code==27 && part!=0
        pw_store!(p,17,0.0); pw_store!(p,18,0.0); release(changed!(m,true)); return Int32(1)
    elseif (code==13 || code==32) && part!=0
        command=part==1 ? Int32(5) : part==2 ? ((flags&2)==0 ? Int32(3) : Int32(4)) : Int32(2)
        changed=portable_window_command!(p,id,command)!=0
        if command==2 && changed; pw_store!(p,17,0.0); pw_store!(p,18,0.0); end
        release(changed!(m,changed)); return Int32(1)
    end
    return Int32(0)
end
function wmChromeFocus()::Float64
    p=wmstate(); pw_load(p,17)*4.0+pw_load(p,18)
end
@inline function focus_rect!(ops::Int32,x::Float64,y::Float64,w::Float64,h::Float64,color::Float64)
    r=object()
    setnum(r,Val(:x),x); setnum(r,Val(:y),y); setnum(r,Val(:w),w); setnum(r,Val(:h),h); setnum(r,Val(:color),color)
    empty=str(Val(Symbol(""))); setprop(r,Val(:text),empty); release(empty)
    setnum(r,Val(:tx),0.0); setnum(r,Val(:ty),0.0); setnum(r,Val(:px),1.0); setnum(r,Val(:ink),color)
    setnum(r,Val(:limit),0.0); setnum(r,Val(:mono),0.0); setnum(r,Val(:shadow),0.0); setnum(r,Val(:roundflag),0.0)
    setnum(r,Val(:cx),0.0); setnum(r,Val(:cy),0.0); setnum(r,Val(:cw),0.0); setnum(r,Val(:ch),0.0)
    push(ops,r); release(r); nothing
end
"""Append a visible focus outline using the existing scene rectangle ABI."""
function wmChromePaint(scene::Int32)::Int32
    p=wmstate(); id=pw_int(pw_load(p,17)); part=pw_int(pw_load(p,18))
    (!validid(id) || part<1 || part>3) && return Int32(0)
    b=pw_base(id); flags=pw_flags(p,b); (flags&1)==0 && return Int32(0)
    x=pw_load(p,b+2); y=pw_load(p,b+3); width=pw_load(p,b+4); h=min(pw_load(p,b+5),pw_load(p,b+8))
    cap=min(h,width/(((flags&4)!=0 && (flags&8)!=0) ? 2.0 : 1.0))
    left=(flags&8)!=0 ? cap : 0.0; right=(flags&4)!=0 ? cap : 0.0
    if part==1; x+=left; width-=left+right
    elseif part==2; width=left
    else; x+=width-right; width=right
    end
    width=max(0.0,width-4.0); h=max(0.0,h-4.0); x+=2.0; y+=2.0
    (width<2 || h<2) && return Int32(0)
    ops=handle(scene,Val(:ops)); color=6737151.0
    focus_rect!(ops,x,y,width,2.0,color); focus_rect!(ops,x,y+h-2.0,width,2.0,color)
    focus_rect!(ops,x,y,2.0,h,color); focus_rect!(ops,x+width-2.0,y,2.0,h,color)
    release(ops); return Int32(1)
end
@inline function eqphase(h::Int32,name::Val)
    s=str(name); yes=BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,h,s)!=0; release(s); yes
end

"""Raw stage pointer dispatch. Phases down/move/up/cancel are 1/2/3/4;
modifier bit 2 denotes Ctrl. Returns 1 while the manager owns the gesture,
0 when content/the host owns it, and -1 for a down outside every window.
"""
function wmPointerRaw(m::Int32,phase::Int32,x::Float64,y::Float64,id::Float64,mods::Int32)::Int32
    p=wmstate(); before=pw_load(p,16)
    result=(phase>=1 && phase<=4 && isfinite(x) && isfinite(y) && isfinite(id) && id>=-2147483648.0 && id<=2147483647.0) ? portable_window_pointer!(p,phase,Base.unsafe_trunc(Int32,id),x,y,Int32(1),mods) : Int32(0)
    release(changed!(m,pw_load(p,16)!=before)); result
end
function wmPointer(m::Int32,phase::Int32,x::Float64,y::Float64,id::Float64)::Int32
    p=wmstate(); before=pw_load(p,16)
    op=eqphase(phase,Val(:down)) ? Int32(1) : eqphase(phase,Val(:move)) ? Int32(2) : eqphase(phase,Val(:up)) ? Int32(3) : eqphase(phase,Val(:cancel)) ? Int32(4) : Int32(0)
    result=(op!=0 && isfinite(x) && isfinite(y) && isfinite(id) && id>=-2147483648.0 && id<=2147483647.0) ? portable_window_pointer!(p,op,Base.unsafe_trunc(Int32,id),x,y,Int32(1),Int32(0)) : Int32(0)
    release(changed!(m,pw_load(p,16)!=before)); boolean(result==1)
end
include("portable_window_overlays.jl")

end
