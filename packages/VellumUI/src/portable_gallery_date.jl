"""Scalar Julia calendar transitions for the stock Gallery date control."""
module PortableGalleryDate
using ..BrowserWire
using ..PortableProperties
const P=PortableProperties
@inline leap(y::Int32) = (y%Int32(4)==0 && (y%Int32(100)!=0 || y%Int32(400)==0))
@inline monthdays(y::Int32,m::Int32) = m==2 ? (leap(y) ? Int32(29) : Int32(28)) : (m==4 || m==6 || m==9 || m==11 ? Int32(30) : Int32(31))
@inline function read_date(id::Int32)
    p=P.record(id);q=P.word(p,Int32(8));q==0 && return (Int32(2000),Int32(1),Int32(1))
    b=P.address(q);n=unsafe_load(Ptr{Int32}(b));n==10 || return (Int32(2000),Int32(1),Int32(1))
    s=Ptr{UInt16}(b+4)
    digit(i)=Int32(unsafe_load(s,i))-Int32(48)
    return (Base.unsafe_trunc(Int32,digit(1)*1000+digit(2)*100+digit(3)*10+digit(4)),Base.unsafe_trunc(Int32,digit(6)*10+digit(7)),Base.unsafe_trunc(Int32,digit(9)*10+digit(10)))
end
@inline function write_date(id::Int32,y::Int32,m::Int32,d::Int32)
    q=workspace()+Int32(13_899_600);p=P.address(q);unsafe_store!(Ptr{Int32}(p),Int32(10));s=Ptr{UInt16}(p+4)
    unsafe_store!(s,Base.unsafe_trunc(UInt16,48+y÷1000),1);unsafe_store!(s,Base.unsafe_trunc(UInt16,48+(y÷100)%10),2)
    unsafe_store!(s,Base.unsafe_trunc(UInt16,48+(y÷10)%10),3);unsafe_store!(s,Base.unsafe_trunc(UInt16,48+y%10),4);unsafe_store!(s,UInt16(45),5)
    unsafe_store!(s,Base.unsafe_trunc(UInt16,48+m÷10),6);unsafe_store!(s,Base.unsafe_trunc(UInt16,48+m%10),7);unsafe_store!(s,UInt16(45),8)
    unsafe_store!(s,Base.unsafe_trunc(UInt16,48+d÷10),9);unsafe_store!(s,Base.unsafe_trunc(UInt16,48+d%10),10);unsafe_store!(s,UInt16(0),11)
    h=BrowserWire.foreign(Val(:wire_copy_text),Int32,q);(@inline P.writeProperty(id,h));release(h);nothing
end
@inline function settext(id::Int32,s::Val)
    h=str(s);(@inline P.writeProperty(id,h));release(h);nothing
end
@inline function prefix(hit::Int32,s::Val)::Bool
    key=handle(hit,Val(:key));v=str(s);r=call_handle(key,Val(:startsWith),v);yes=valueof(r)!=0.0
    release(r);release(v);release(key);yes
end
@inline function classify(hit::Int32)::Int32
    prefix(hit,Val(Symbol("date-"))) || return Int32(0)
    keyeq(hit,:key,Val(Symbol("date-open"))) && return Int32(1)
    keyeq(hit,:key,Val(Symbol("date-prev-year"))) && return Int32(2)
    keyeq(hit,:key,Val(Symbol("date-prev-month"))) && return Int32(3)
    keyeq(hit,:key,Val(Symbol("date-select-month"))) && return Int32(4)
    keyeq(hit,:key,Val(Symbol("date-select-year"))) && return Int32(5)
    keyeq(hit,:key,Val(Symbol("date-next-month"))) && return Int32(6)
    keyeq(hit,:key,Val(Symbol("date-next-year"))) && return Int32(7)
    keyeq(hit,:key,Val(Symbol("date-cancel"))) && return Int32(8)
    keyeq(hit,:key,Val(Symbol("date-save"))) && return Int32(9)
    value=num(hit,:value);isfinite(value) || return Int32(0)
    v=Base.unsafe_trunc(Int32,value)
    prefix(hit,Val(Symbol("date-day-"))) && 1<=v<=31 && return Int32(9)+v
    prefix(hit,Val(Symbol("date-month-"))) && 1<=v<=12 && return Int32(40)+v
    if prefix(hit,Val(Symbol("date-year-"))) && 1000<=v<=9999
        y,_,_=read_date(P.gallery_id(Int32(0),Int32(17)))
        start=clamp(y-Int32(5),Int32(1000),Int32(9988))
        return Int32(53)+v-start
    end
    return Int32(0)
end
@inline function action(which::Int32,id::Int32)::Int32
    date=P.gallery_id(which,Int32(16));draft=P.gallery_id(which,Int32(17));opened=P.gallery_id(which,Int32(18));selection=P.gallery_id(which,Int32(19))
    if id==1
        h=(@inline P.readProperty(date));(@inline P.writeProperty(draft,h));release(h);P.set_bool!(opened,true);settext(selection,Val(Symbol("")));return Int32(1)
    elseif id==8
        P.set_bool!(opened,false);settext(selection,Val(Symbol("")));return Int32(1)
    elseif id==9
        h=(@inline P.readProperty(draft));(@inline P.writeProperty(date,h));release(h);P.set_bool!(opened,false);settext(selection,Val(Symbol("")));return Int32(1)
    elseif id==4 || id==5
        v=(@inline P.readProperty(selection));wanted=id==4 ? str(Val(:month)) : str(Val(:year))
        same=BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,v,wanted)!=0
        if same;settext(selection,Val(Symbol("")));else;(@inline P.writeProperty(selection,wanted));end
        release(wanted);release(v);return Int32(1)
    end
    y,m,d=read_date(draft)
    if id==2;y-=Int32(1)
    elseif id==3;m-=Int32(1)
    elseif id==6;m+=Int32(1)
    elseif id==7;y+=Int32(1)
    elseif 10<=id<=40;d=id-Int32(9)
    elseif 41<=id<=52;m=id-Int32(40);settext(selection,Val(Symbol("")))
    elseif 53<=id<=64;y=clamp(y-Int32(5),Int32(1000),Int32(9988))+id-Int32(53);settext(selection,Val(Symbol("")))
    else;return Int32(0);end
    if m<1;m=Int32(12);y-=Int32(1);elseif m>12;m=Int32(1);y+=Int32(1);end
    1000<=y<=9999 || return Int32(0)
    d=min(d,monthdays(y,m));write_date(draft,y,m,d);return Int32(1)
end
end
