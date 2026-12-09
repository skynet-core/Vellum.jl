"""Portable modal demo: state, geometry, painting, and input live in Julia/Wasm."""
module PortableModal
using ..BrowserWire
using ..FractalClockKernel
using ..PortableText
using ..PortableSettingsStyle
const K=FractalClockKernel
const T=PortableText
include("portable_modal_model.jl")
const BASE=Int32(13_901_000)
@inline mem()=Ptr{UInt8}(UInt(reinterpret(UInt32,workspace())))
@inline get(i::Int32)=K.i32(mem(),BASE+Int32(4)*i)
@inline put(i::Int32,v::Int32)=K.i32!(mem(),BASE+Int32(4)*i,v)
@inline active()=get(Int32(0))!=0
@inline top()=get(Int32(0))
@inline function open!(kind::Int32)
    put(Int32(0),kind);put(Int32(1),Int32(0));put(Int32(2),kind==1 ? Int32(1) : Int32(4));nothing
end
@inline function transition!(event::Int32)
    before=top();next,nested,dropdown,role=modal_transition(before,get(Int32(3)),get(Int32(1)),get(Int32(4)),event)
    put(Int32(0),next);put(Int32(3),nested);put(Int32(1),dropdown);put(Int32(4),role)
    if before!=3 && next==3
        K.f64!(mem(),BASE+Int32(48),now_ms());schedule!()
    end
    next==1 && before==2 && put(Int32(2),Int32(3))
    next==2 && before==1 && put(Int32(2),Int32(4))
    nothing
end
@inline dismiss!()=transition!(Int32(0))
@inline activate!(id::Int32)=transition!(id)
@inline function schedule!()
    win=global_handle(Val(:window));cb=module_handle(Val(:modalFinish));delay=number(50.0)
    release(call_handle(win,Val(:setTimeout),cb,delay));release(delay);release(cb);release(win);nothing
end
function modalFinish()::Int32
    if top()==3
        if now_ms()-K.f64(mem(),BASE+Int32(48))>=1200.0
            put(Int32(0),Int32(0));put(Int32(3),Int32(0));T.focus_canvas!()
        else
            schedule!()
        end
        T.invalidate()
    end
    return Int32(0)
end
@inline function set_scale!(state::Int32,width::Float64,height::Float64)
    scale=num(state,:fontScale)/100.0;host=num(state,:hostTextSize)/16.0
    isfinite(scale) && scale>0 || (scale=1.0);isfinite(host) && host>0 || (host=1.0)
    scale*=host*max(1.0,min(1.35,width/1920.0))
    K.f64!(mem(),BASE+Int32(56),min(scale,max(0.05,(width-16.0)/264.0),max(0.05,(height-16.0)/155.0)));nothing
end
@inline function scale()::Float64
    z=K.f64(mem(),BASE+Int32(56));isfinite(z) && z>0 ? z : 1.0
end
@inline function bounds(width::Float64,height::Float64)
    z=scale();w=(top()==1 ? 264.0 : 240.0)*z;h=(top()==1 ? 132.0 : 155.0)*z
    (max(0.0,(width-w)/2),max(0.0,(height-h)/2),w,h)
end
@inline function field_bounds(width::Float64,height::Float64)
    a,b,w,h=bounds(width,height);z=scale();(a+8z,b+42z,w-16z,20z)
end
@inline inside(x,y,a,b,w,h)=x>=a && y>=b && x<a+w && y<b+h
@inline function hit(x::Float64,y::Float64,width::Float64,height::Float64)::Int32
    a,b,w,h=bounds(width,height);z=scale();x=(x-a)/z;y=(y-b)/z;w/=z;h/=z;a=0.0;b=0.0
    if top()==1
        get(Int32(1))!=0 && inside(x,y,a+8,b+90,90.0,24.0) && return Int32(6)
        get(Int32(1))!=0 && inside(x,y,a+8,b+114,90.0,24.0) && return Int32(7)
        inside(x,y,a+8,b+42,w-16.0,20.0) && return Int32(1)
        inside(x,y,a+8,b+66,90.0,22.0) && return Int32(2)
        inside(x,y,a+w-69,b+100,61.0,25.0) && return Int32(3)
        inside(x,y,a+w-140,b+100,65.0,25.0) && return Int32(4)
    elseif top()==2
        inside(x,y,a+20,b+105,90.0,25.0) && return Int32(4)
        inside(x,y,a+118,b+105,95.0,25.0) && return Int32(5)
    end
    inside(x,y,a,b,w,h) ? Int32(0) : Int32(-1)
end
@inline function text(ops::Int32,label::Val,x::Float64,y::Float64,size::Float64,color::Float64,w::Float64)
    h=str(label);T.textop!(ops,h,x,y,size*scale(),w,color);release(h);nothing
end
@inline function round!(ops::Int32,x::Float64,y::Float64,w::Float64,h::Float64,radius::Float64,color::Float64,width::Float64,height::Float64)
    ctor=global_handle(Val(:Object));o=BrowserWire.invoke(ctor);release(ctor)
    empty=str(Val(Symbol("")));setprop(o,Val(:text),empty);release(empty);T.setnum(o,Val(:mono),0.0)
    T.setnum(o,Val(:x),0.0);T.setnum(o,Val(:y),0.0);T.setnum(o,Val(:w),0.0);T.setnum(o,Val(:h),0.0)
    T.setnum(o,Val(:color),radius);T.setnum(o,Val(:tx),x);T.setnum(o,Val(:ty),y);T.setnum(o,Val(:px),w);T.setnum(o,Val(:ink),color);T.setnum(o,Val(:limit),h)
    T.setnum(o,Val(:shadow),0.0);T.setnum(o,Val(:roundflag),1.0);T.setnum(o,Val(:cx),0.0);T.setnum(o,Val(:cy),0.0);T.setnum(o,Val(:cw),width);T.setnum(o,Val(:ch),height)
    release(call_handle(ops,Val(:push),o));release(o);nothing
end
@inline function button(ops::Int32,label::Val,x::Float64,y::Float64,w::Float64,fg::Float64,control::Float64)
    z=scale();round!(ops,x,y,w,25.0*z,3.0*z,control,100000.0,100000.0);text(ops,label,x+6.0*z,y+17.0*z,13.0,fg,w-12.0*z)
end
@inline function backdrop!(ops::Int32,width::Float64,height::Float64)
    # A translucent shadow operation supplies the viewport backdrop.
    ctor=global_handle(Val(:Object));o=BrowserWire.invoke(ctor);release(ctor)
    empty=str(Val(Symbol("")));setprop(o,Val(:text),empty);release(empty);T.setnum(o,Val(:mono),0.0)
    T.setnum(o,Val(:x),0.0);T.setnum(o,Val(:y),0.0);T.setnum(o,Val(:w),0.0);T.setnum(o,Val(:h),0.0)
    T.setnum(o,Val(:color),0.0);T.setnum(o,Val(:tx),0.0);T.setnum(o,Val(:ty),0.0);T.setnum(o,Val(:px),width);T.setnum(o,Val(:ink),0.0);T.setnum(o,Val(:limit),height);T.setnum(o,Val(:shadow),100.0);T.setnum(o,Val(:roundflag),0.0)
    release(call_handle(ops,Val(:push),o));release(o)
    nothing
end
@inline function shadow!(ops::Int32,x::Float64,y::Float64,w::Float64,h::Float64,z::Float64)
    ctor=global_handle(Val(:Object));o=BrowserWire.invoke(ctor);release(ctor)
    empty=str(Val(Symbol("")));setprop(o,Val(:text),empty);release(empty);T.setnum(o,Val(:mono),0.0)
    T.setnum(o,Val(:x),0.0);T.setnum(o,Val(:y),0.0);T.setnum(o,Val(:w),0.0);T.setnum(o,Val(:h),0.0)
    T.setnum(o,Val(:color),6.0*z);T.setnum(o,Val(:tx),x);T.setnum(o,Val(:ty),y+3.0*z);T.setnum(o,Val(:px),w);T.setnum(o,Val(:ink),12.0*z);T.setnum(o,Val(:limit),h);T.setnum(o,Val(:shadow),100.0);T.setnum(o,Val(:roundflag),0.0)
    release(call_handle(ops,Val(:push),o));release(o);nothing
end
@inline function outline!(ops::Int32,x::Float64,y::Float64,w::Float64,h::Float64)
    c=7845620.0;T.rect!(ops,x,y,w,1.0,c);T.rect!(ops,x,y+h-1.0,w,1.0,c)
    T.rect!(ops,x,y,1.0,h,c);T.rect!(ops,x+w-1.0,y,1.0,h,c);nothing
end
@inline function darktheme(state::Int32)
    keyeq(state,:theme,Val(:dark)) && return true
    keyeq(state,:theme,Val(:system)) || return false
    win=global_handle(Val(:window));query=str(Val(Symbol("(prefers-color-scheme: dark)")));match=call_handle(win,Val(:matchMedia),query)
    dark=num(match,:matches)!=0.0;release(match);release(query);release(win);dark
end
@inline function card!(ops::Int32,result::Int32,state::Int32,width::Float64,height::Float64)
    dark=darktheme(state);panel=PortableSettingsStyle.resolved_color(Int32(0),dark);control=PortableSettingsStyle.resolved_color(Int32(2),dark);fg=PortableSettingsStyle.resolved_color(Int32(3),dark)
    a,b,w,h=bounds(width,height);z=scale()
    shadow!(ops,a,b,w,h,z)
    round!(ops,a,b,w,h,6.0*z,control,width,height);round!(ops,a+1.0*z,b+1.0*z,w-2.0*z,h-2.0*z,5.0*z,panel,width,height)
    if top()==1
        text(ops,Val(Symbol("Edit User")),a+8*z,b+20*z,16.0,fg,w-16*z)
        text(ops,Val(Symbol("Name:")),a+8*z,b+39*z,13.0,fg,w-16*z)
        T.rect!(ops,a+8*z,b+42*z,w-16.0*z,20.0*z,dark ? 2236962.0 : 16777215.0)
        name=T.get(T.REGISTRY)!=0 && T.get(T.REGISTRY_CAPACITY)>=16 && T.get(T.slot(Int32(16)))!=0 ? T.unpack(T.model(Int32(16))) : str(Val(Symbol("John Doe")))
        T.get(T.FOCUSED)!=16 && T.textop!(ops,name,a+13*z,b+57*z,13.0*z,max(0.0,w-26.0*z),fg);release(name)
        button(ops,get(Int32(4))==0 ? Val(Symbol("user  ▾")) : Val(Symbol("admin  ▾")),a+8*z,b+66*z,90.0*z,fg,control)
        text(ops,Val(:Role),a+104*z,b+83*z,13.0,fg,max(0.0,w-112.0*z))
        T.rect!(ops,a+8*z,b+94*z,w-16.0*z,1.0*z,control)
        button(ops,Val(:Cancel),a+w-140*z,b+100*z,65.0*z,fg,control);button(ops,Val(:Save),a+w-69*z,b+100*z,61.0*z,fg,control)
        if get(Int32(1))!=0
            button(ops,Val(:user),a+8*z,b+90*z,90.0*z,fg,control);button(ops,Val(:admin),a+8*z,b+114*z,90.0*z,fg,control)
        end
        T.get(T.FOCUSED)==16 && (T.modal_geometry!(a+8*z,b+42*z,w-16.0*z,20.0*z);T.paint!(result))
        focus=get(Int32(2))
        if focus==1;outline!(ops,a+8*z,b+42*z,w-16.0*z,20.0*z)
        elseif focus==2;outline!(ops,a+8*z,b+66*z,90.0*z,25.0*z)
        elseif focus==3;outline!(ops,a+w-69*z,b+100*z,61.0*z,25.0*z)
        elseif focus==4;outline!(ops,a+w-140*z,b+100*z,65.0*z,25.0*z);end
    elseif top()==3
        text(ops,Val(Symbol("Saving…")),a+20*z,b+45*z,16.0,fg,w-40*z)
        T.rect!(ops,a+20*z,b+70*z,w-40*z,10.0*z,control)
        progress=clamp((now_ms()-K.f64(mem(),BASE+Int32(48)))/1200.0,0.0,1.0)
        T.rect!(ops,a+20*z,b+70*z,max(0.0,w-40*z)*progress,10.0*z,7381744.0)
    else
        text(ops,Val(Symbol("Save?")),a+20*z,b+30*z,16.0,fg,w-40*z)
        text(ops,Val(Symbol("Are you sure?")),a+20*z,b+56*z,13.0,fg,w-40*z)
        button(ops,Val(Symbol("Yes Please")),a+20*z,b+105*z,90.0*z,fg,control);button(ops,Val(Symbol("No Thanks")),a+118*z,b+105*z,95.0*z,fg,control)
        focus=get(Int32(2));focus==4 ? outline!(ops,a+20*z,b+105*z,90.0*z,25.0*z) : outline!(ops,a+118*z,b+105*z,95.0*z,25.0*z)
    end
    nothing
end
@inline function paint!(result::Int32,state::Int32,width::Float64,height::Float64)
    active() || return nothing
    ops=handle(result,Val(:ops));backdrop!(ops,width,height)
    current=top()
    if current!=1 && get(Int32(3))!=0
        put(Int32(0),Int32(1));card!(ops,result,state,width,height);put(Int32(0),current)
        backdrop!(ops,width,height)
    end
    card!(ops,result,state,width,height);release(ops);nothing
end
end
