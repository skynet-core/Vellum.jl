"""Text cursor appearance and blink settings for portable text editors."""
module PortableSettingsCaret
using ..BrowserWire
using ..PortableProperties
const P=PortableProperties
@inline width()=P.number_at(Int32(186))
@inline color()=P.number_at(Int32(187))
@inline blink()=P.bool_at(Int32(188))
@inline on_ms()=P.number_at(Int32(189))
@inline off_ms()=P.number_at(Int32(190))
@inline height()=24.0+(P.bool_at(Int32(185)) ? 168.0 : 0.0)
@inline function hit(p,key::Val,label::Val,x,y,w,h)
    k=str(key);t=str(Val(:button));v=str(Val(Symbol("")));l=str(label)
    a=number(x);b=number(y);c=number(w);d=number(h)
    release(call_handle(p,Val(:hit),k,t,v,l,a,b,c,d));release(k);release(t);release(v);release(l);release(a);release(b);release(c);release(d)
end
@inline function row(p,down::Val,up::Val,label::Val,value,x,y,w,z,ink,control)
    call_method(p,:text,label,x,y+15z,12z,ink,max(0.0,w-100z));left=x+w-96z
    call_method(p,:round,left,y+z,20z,20z,3z,control);call_method(p,:text,Val(Symbol("−")),left+4z,y+15z,12z,ink,14z);hit(p,down,label,left,y,20z,22z)
    n=number(value);s=call_handle(n,Val(:toString));a=number(left+25z);b=number(y+15z);c=number(12z);d=number(ink);e=number(46z)
    release(call_handle(p,Val(:text),s,a,b,c,d,e));release(n);release(s);release(a);release(b);release(c);release(d);release(e)
    call_method(p,:round,left+74z,y+z,20z,20z,3z,control);call_method(p,:text,Val(Symbol("+")),left+78z,y+15z,12z,ink,14z);hit(p,up,label,left+74z,y,20z,22z)
    y+24z
end
@inline function draw(p,x,y,w,z,ink,control)
    opened=P.bool_at(Int32(185))
    if opened;call_method(p,:text,Val(Symbol("▾")),x,y+15z,12z,ink,14z)
    else;call_method(p,:text,Val(Symbol("▸")),x,y+15z,12z,ink,14z);end
    call_method(p,:text,Val(Symbol("Text cursor")),x+16z,y+15z,12z,ink,w-16z);hit(p,Val(:caret_group),Val(Symbol("Text cursor")),x,y,w,22z);y+=24z
    opened || return y
    x+=10z;w-=10z
    y=row(p,Val(:caret_width_down),Val(:caret_width_up),Val(Symbol("Width (px)")),width(),x,y,w,z,ink,control)
    col=Base.unsafe_trunc(UInt32,color())
    y=row(p,Val(:caret_red_down),Val(:caret_red_up),Val(:Red),Float64((col>>16)&UInt32(255)),x,y,w,z,ink,control)
    y=row(p,Val(:caret_green_down),Val(:caret_green_up),Val(:Green),Float64((col>>8)&UInt32(255)),x,y,w,z,ink,control)
    y=row(p,Val(:caret_blue_down),Val(:caret_blue_up),Val(:Blue),Float64(col&UInt32(255)),x,y,w,z,ink,control)
    call_method(p,:text,Val(:Blink),x,y+15z,12z,ink,w-80z);call_method(p,:round,x+w-76z,y+z,74z,20z,3z,control)
    if blink();call_method(p,:text,Val(:On),x+w-70z,y+15z,12z,ink,60z)
    else;call_method(p,:text,Val(:Off),x+w-70z,y+15z,12z,ink,60z);end
    hit(p,Val(:caret_blink),Val(:Blink),x+w-76z,y,74z,22z);y+=24z
    y=row(p,Val(:caret_on_down),Val(:caret_on_up),Val(Symbol("On (ms)")),on_ms(),x,y,w,z,ink,control)
    row(p,Val(:caret_off_down),Val(:caret_off_up),Val(Symbol("Off (ms)")),off_ms(),x,y,w,z,ink,control)
end
@inline function classify(h::Int32)::Int32
    keyeq(h,:key,Val(:caret_group)) && return Int32(110)
    keyeq(h,:key,Val(:caret_width_down)) && return Int32(111)
    keyeq(h,:key,Val(:caret_width_up)) && return Int32(112)
    keyeq(h,:key,Val(:caret_red_down)) && return Int32(113)
    keyeq(h,:key,Val(:caret_red_up)) && return Int32(114)
    keyeq(h,:key,Val(:caret_green_down)) && return Int32(115)
    keyeq(h,:key,Val(:caret_green_up)) && return Int32(116)
    keyeq(h,:key,Val(:caret_blue_down)) && return Int32(117)
    keyeq(h,:key,Val(:caret_blue_up)) && return Int32(118)
    keyeq(h,:key,Val(:caret_blink)) && return Int32(119)
    keyeq(h,:key,Val(:caret_on_down)) && return Int32(120)
    keyeq(h,:key,Val(:caret_on_up)) && return Int32(121)
    keyeq(h,:key,Val(:caret_off_down)) && return Int32(122)
    keyeq(h,:key,Val(:caret_off_up)) && return Int32(123)
    Int32(0)
end
@inline function activate(id::Int32)::Int32
    if id==110;P.set_bool!(Int32(185),!P.bool_at(Int32(185)))
    elseif id==111 || id==112;P.set_number!(Int32(186),clamp(width()+(id==111 ? -0.5 : 0.5),0.5,10.0))
    elseif 113<=id<=118
        off=id-Int32(113);shift=Int32(16)-Int32(8)*(off÷Int32(2));old=Base.unsafe_trunc(UInt32,color());v=Int32((old>>shift)&UInt32(255));v=clamp(v+(isodd(off) ? Int32(1) : Int32(-1)),Int32(0),Int32(255));mask=UInt32(255)<<shift
        P.set_number!(Int32(187),Float64((old & ~mask)|(UInt32(v)<<shift)))
    elseif id==119;P.set_bool!(Int32(188),!blink())
    elseif 120<=id<=123
        slot=id<=121 ? Int32(189) : Int32(190);P.set_number!(slot,clamp(P.number_at(slot)+(isodd(id) ? 100.0 : -100.0),100.0,5000.0))
    else;return Int32(0);end
    Int32(1)
end
end
