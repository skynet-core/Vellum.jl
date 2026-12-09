"""Raw Fractal Clock controls. The Julia-compiled clock module owns state."""
module PortableClockInput
using ..BrowserWire
@inline function classify(hit::Int32,state::Int32)::Int32
    keyeq(state,:app,Val(:clock)) || return Int32(0)
    keyeq(hit,:key,Val(Symbol("app-clock-settings"))) && return Int32(1)
    keyeq(hit,:key,Val(Symbol("app-clock-pause"))) && return Int32(2)
    keyeq(hit,:key,Val(Symbol("app-clock-reset"))) && return Int32(3)
    keyeq(hit,:key,Val(Symbol("app-clock-view"))) && return Int32(4)
    keyeq(hit,:key,Val(Symbol("app-clock-zoom"))) && return Int32(10)
    keyeq(hit,:key,Val(Symbol("app-clock-width"))) && return Int32(11)
    keyeq(hit,:key,Val(Symbol("app-clock-depth"))) && return Int32(12)
    keyeq(hit,:key,Val(Symbol("app-clock-length"))) && return Int32(13)
    keyeq(hit,:key,Val(Symbol("app-clock-luminance"))) && return Int32(14)
    keyeq(hit,:key,Val(Symbol("app-clock-width-factor"))) && return Int32(15)
    return Int32(0)
end
@inline kernel(state::Int32)::Int32=handle(state,Val(:clockKernel))
@inline exists(h::Int32)=h!=Int32(2) && h!=Int32(4)
@inline function get(k::Int32,slot::Int32)::Float64
    i=number(Float64(slot));v=call_handle(k,Val(:get),i);value=valueof(v);release(v);release(i);value
end
@inline function set(k::Int32,slot::Int32,value::Float64)
    i=number(Float64(slot));v=number(value);r=call_handle(k,Val(:set),i,v);release(r);release(v);release(i);nothing
end
@inline function drag(state::Int32,phase::Int32,x::Float64)::Int32
    k=kernel(state);exists(k) || (release(k);return Int32(0))
    a=number(Float64(phase));b=number(x);r=call_handle(k,Val(:drag),a,b);release(r);release(b);release(a);release(k);Int32(1)
end
@inline function activate(state::Int32,id::Int32)::Int32
    k=kernel(state);exists(k) || (release(k);return Int32(0))
    if id==1 || id==2
        slot=id==1 ? Int32(7) : Int32(6);set(k,slot,get(k,slot)==0.0 ? 1.0 : 0.0)
    elseif id==3
        r=call_handle(k,Val(:reset));release(r)
    else
        release(k);return Int32(0)
    end
    release(k);Int32(1)
end
@inline function slider_value(state::Int32,id::Int32,value::Float64)::Int32
    10<=id<=15 && isfinite(value) || return Int32(0)
    k=kernel(state);exists(k) || (release(k);return Int32(0))
    slot=id-Int32(10);hi=slot==1 ? 5.0 : slot==2 ? 14.0 : 1.0;step=slot==2 ? 1.0 : 0.01
    set(k,slot,clamp(floor(clamp(value,0.0,hi)/step+0.5)*step,0.0,hi));release(k);Int32(1)
end
@inline function current(state::Int32,id::Int32)::Float64
    k=kernel(state);exists(k) || (release(k);return NaN)
    value=get(k,id-Int32(10));release(k);return value
end
@inline function slider_pointer(state::Int32,id::Int32,x::Float64,left::Float64,width::Float64)::Int32
    isfinite(x) && isfinite(left) && isfinite(width) && width>0 || return Int32(0)
    hi=id==11 ? 5.0 : id==12 ? 14.0 : 1.0
    slider_value(state,id,clamp((x-left)/width,0.0,1.0)*hi)
end
@inline function key(state::Int32,id::Int32,code::Int32)::Int32
    k=kernel(state);exists(k) || (release(k);return Int32(0))
    if id==4 && (code==37 || code==39)
        set(k,Int32(8),get(k,Int32(8))+(code==37 ? -0.1 : 0.1));release(k);return Int32(1)
    end
    if 10<=id<=15 && (code==35 || code==36 || 37<=code<=40)
        slot=id-Int32(10);hi=id==11 ? 5.0 : id==12 ? 14.0 : 1.0;step=id==12 ? 1.0 : 0.01
        prior=get(k,slot);release(k)
        value=code==36 ? 0.0 : code==35 ? hi : prior+(code==37 || code==40 ? -step : step)
        return slider_value(state,id,value)
    end
    release(k);Int32(0)
end
end
