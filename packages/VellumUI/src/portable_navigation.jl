"""Julia-owned navigation. Platform services and window handles are borrowed."""
module PortableNavigation
using ..BrowserWire
using ..PortableProperties
using ..PortableWindowManager
const WM=PortableWindowManager
include("portable_navigation_kernel.jl")
const P=PortableProperties
const APP=Int32(1); const THEME=Int32(2); const BACKEND=Int32(3)
const RENDERER=Int32(4); const MODE=Int32(5); const WINDOW=Int32(6)
const ORGANIZE=Int32(7); const FILE=Int32(8); const SCROLL=Int32(9)
@inline packed(family::Int32,id::Int32)=(family<<8)|id
@inline function classify(hit::Int32,manager::Int32)::Int32
    # Sidebar and toolbar controls belong to the desktop, not floating bodies.
    keyeq(hit,:win,Val(Symbol(""))) || return Int32(0)
    if keyeq(hit,:kind,Val(:apptab))
        id=keyeq(hit,:value,Val(:demos)) ? 1 : keyeq(hit,:value,Val(:http)) ? 2 : keyeq(hit,:value,Val(:clock)) ? 3 : keyeq(hit,:value,Val(:paint3d)) ? 4 : keyeq(hit,:value,Val(:rendering)) ? 5 : 0
        return packed(APP,Int32(id))
    elseif keyeq(hit,:key,Val(Symbol("theme-system")))
        return packed(THEME,Int32(1))
    elseif keyeq(hit,:key,Val(Symbol("theme-dark")))
        return packed(THEME,Int32(2))
    elseif keyeq(hit,:key,Val(Symbol("theme-light")))
        return packed(THEME,Int32(3))
    elseif keyeq(hit,:kind,Val(:backend))
        return packed(BACKEND,Int32(1))
    elseif keyeq(hit,:kind,Val(:renderer))
        id=keyeq(hit,:value,Val(:canvas)) ? 1 : keyeq(hit,:value,Val(:webgl2)) ? 2 : keyeq(hit,:value,Val(:webgpu)) ? 3 : 0
        return packed(RENDERER,Int32(id))
    elseif keyeq(hit,:key,Val(:reactive))
        return packed(MODE,Int32(1))
    elseif keyeq(hit,:key,Val(:continuous))
        return packed(MODE,Int32(2))
    elseif keyeq(hit,:kind,Val(:window))
        key=handle(hit,Val(:value));win=call_handle(manager,Val(:get),key);id=num(win,:interactionId)
        release(win);release(key)
        return isfinite(id) && 1<=id<=255 ? packed(WINDOW,Base.unsafe_trunc(Int32,id)) : Int32(0)
    elseif keyeq(hit,:key,Val(Symbol("compact-picker-scroll")))
        return packed(SCROLL,Int32(1))
    elseif keyeq(hit,:kind,Val(:organize))
        return packed(ORGANIZE,Int32(1))
    elseif keyeq(hit,:key,Val(:file))
        return packed(FILE,Int32(1))
    end
    return Int32(0)
end
@inline function text!(id::Int32,v::Val)
    h=str(v);@inline P.writeProperty(id,h);release(h);nothing
end
@inline function notify(invalidate::Int32)
    result=BrowserWire.invoke(invalidate);release(result);nothing
end
@inline function bind2(name::Val,a::Int32,b::Int32)
    f=module_handle(name);u=global_handle(Val(:undefined));out=call_handle(f,Val(:bind),u,a,b)
    release(u);release(f);out
end
@inline function bind3(name::Val,a::Int32,b::Int32,c::Int32)
    f=module_handle(name);u=global_handle(Val(:undefined));out=call_handle(f,Val(:bind),u,a,b,c)
    release(u);release(f);out
end
function navRendererResult(state::Int32,invalidate::Int32,result::Int32)::Int32
    superseded=num(result,:superseded)
    if !isfinite(superseded) || superseded==0.0
        # The renderer may replace its canvas before the Promise settles.
        # Keep logical focus until the new surface has received browser focus.
        p=Ptr{Int32}(UInt(reinterpret(UInt32,workspace()))+UInt(13_900_136))
        unsafe_store!(p,Int32(0))
        ok=num(result,:ok)
        message=ok!=0.0 && isfinite(ok) ? str(Val(Symbol(""))) : handle(result,Val(:error))
        setprop(state,Val(:rendererMessage),message);release(message);notify(invalidate)
    end
    return keep(result)
end
function navClockReady(state::Int32,host::Int32,invalidate::Int32,kernel::Int32)::Int32
    setprop(state,Val(:clockKernel),kernel)
    release(call_handle(host,Val(:attachClock),state,kernel))
    now=call_handle(host,Val(:clockNow));release(call_handle(kernel,Val(:tick),now));release(now)
    setprop(state,Val(:clockLoading),Int32(8));notify(invalidate)
    return keep(kernel)
end
function navClockError(state::Int32,invalidate::Int32,error::Int32)::Int32
    string=global_handle(Val(:String));message=BrowserWire.invoke(string,error);release(string)
    setprop(state,Val(:clockError),message);release(message)
    setprop(state,Val(:clockLoading),Int32(8));notify(invalidate)
    return keep(error)
end
@inline function clock!(state::Int32,host::Int32,invalidate::Int32)
    kernel=handle(state,Val(:clockKernel));loading=num(state,:clockLoading)
    if kernel!=Int32(2) && kernel!=Int32(4)
        paused=num(state,:clockPaused)
        if !isfinite(paused) || paused==0.0
            now=call_handle(host,Val(:clockNow));release(call_handle(kernel,Val(:tick),now));release(now)
        end
    elseif !isfinite(loading) || loading==0.0
        setprop(state,Val(:clockLoading),Int32(6))
        promise=call_handle(host,Val(:loadClock));success=bind3(Val(:navClockReady),state,host,invalidate)
        chained=call_handle(promise,Val(:then),success);failure=bind2(Val(:navClockError),state,invalidate)
        release(call_handle(chained,Val(:catch),failure));release(failure);release(chained);release(success);release(promise)
    end
    release(kernel);return nothing
end
@inline function app!(id::Int32)
    id==1 ? text!(P.root_nav_id(Int32(1)),Val(:demos)) : id==2 ? text!(P.root_nav_id(Int32(1)),Val(:http)) : id==3 ? text!(P.root_nav_id(Int32(1)),Val(:clock)) : id==4 ? text!(P.root_nav_id(Int32(1)),Val(:paint3d)) : text!(P.root_nav_id(Int32(1)),Val(:rendering))
end
@inline @generated function extra_geometry!(p::Ptr{Float64},b::Int32,spec::Int32,base::Float64)
    fields=((:x,2),(:y,3),(:w,4),(:h,5),(:titleHeight,8),(:resizeSize,9),(:minWidth,10),(:minHeight,11))
    Expr(:block, (:(let v=num(spec,$(QuoteNode(field))); isfinite(v) && WM.pw_store!(p,b+Int32($offset),v*base); end) for (field,offset) in fields)..., :(nothing))
end
@inline function organize!(manager::Int32,host::Int32,state::Int32,width::Float64,height::Float64)
    p=WM.wmstate();count=WM.pw_int(WM.pw_load(p,4));base=num(state,:hostTextSize)/16.0
    (!isfinite(base) || base<=0.0) && (base=1.0)
    i=Int32(1)
    while i<=min(count,Int32(7))
        nav_default!(p,i,width,height,base);i+=Int32(1)
    end
    config=handle(host,Val(:config));extra=handle(config,Val(:extraWindows))
    n=num(extra,:length);n=isfinite(n) ? n : 0.0
    while i<=count && Float64(i-Int32(8))<n
        index=number(Float64(i-Int32(8)));spec=call_handle(extra,Val(:at),index);release(index)
        b=WM.pw_base(i)
        extra_geometry!(p,b,spec,base)
        WM.pw_store!(p,b+6,Float64(i));WM.pw_fit!(p,b);release(spec);i+=Int32(1)
    end
    release(extra);release(config)
    WM.pw_store!(p,5,0.0);WM.pw_store!(p,14,0.0);WM.pw_store!(p,16,WM.pw_load(p,16)+1.0)
    release(WM.changed!(manager,true));return nothing
end
function activate(family::Int32,id::Int32,state::Int32,manager::Int32,host::Int32,width::Float64,height::Float64,invalidate::Int32)::Int32
    if family==APP && 1<=id<=5
        current=keyeq(state,:app,Val(:demos))
        P.set_bool!(P.root_nav_id(Int32(3)),width<840.0 && id==1 ? (current ? !P.bool_at(P.root_nav_id(Int32(3))) : true) : false)
        app!(id);id==3 && clock!(state,host,invalidate)
    elseif family==THEME && 1<=id<=3
        id==1 ? text!(P.ROOT_THEME,Val(:system)) : id==2 ? text!(P.ROOT_THEME,Val(:dark)) : text!(P.ROOT_THEME,Val(:light))
        P.set_bool!(P.ROOT_SYNC,id==1)
    elseif family==BACKEND
        P.set_bool!(P.root_nav_id(Int32(2)),!P.bool_at(P.root_nav_id(Int32(2))))
    elseif family==MODE && 1<=id<=2
        P.set_bool!(P.root_nav_id(Int32(5)),id==2)
    elseif family==ORGANIZE
        organize!(manager,host,state,width,height)
    elseif family==FILE
        P.set_bool!(P.root_nav_id(Int32(4)),!P.bool_at(P.root_nav_id(Int32(4))))
    elseif family==RENDERER && 1<=id<=3
        target=id==1 ? str(Val(:canvas)) : id==2 ? str(Val(:webgl2)) : str(Val(:webgpu))
        promise=call_handle(host,Val(:switchRenderer),target);callback=bind2(Val(:navRendererResult),state,invalidate)
        release(call_handle(promise,Val(:then),callback));release(callback);release(promise);release(target)
    elseif family==WINDOW && id>0
        declared=handle(manager,Val(:_declared));index=number(Float64(id-Int32(1)));win=call_handle(declared,Val(:at),index)
        key=handle(win,Val(:key));open=num(win,:open)
        closing=open!=0.0 && isfinite(open)
        release(call_handle(manager,closing ? Val(:close) : Val(:open),key))
        release(key);release(win);release(index);release(declared)
        width<840.0 && P.set_bool!(P.root_nav_id(Int32(3)),false)
        return closing ? Int32(1) : Int32(2)
    else
        return Int32(0)
    end
    return Int32(1)
end
@inline function wheel(delta::Float64,compact::Bool,scale::Float64)::Int32
    (!isfinite(delta) || !isfinite(scale) || scale<=0.0) && return Int32(0)
    slot=P.root_nav_id(compact ? Int32(9) : Int32(7));limit=P.number_at(P.root_nav_id(compact ? Int32(10) : Int32(8)))
    current=P.number_at(slot); (!isfinite(limit) || !isfinite(current)) && return Int32(0)
    upper=compact ? limit : limit/scale
    next=clamp(current+(compact ? delta : delta/scale),0.0,max(0.0,upper))
    next==current && return Int32(0);P.set_number!(slot,next);return Int32(1)
end
end
