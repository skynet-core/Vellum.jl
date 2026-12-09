"""Dynamically sized Wasm registry of consumer widget property slot IDs."""
module PortableWidgetRegistry
using ..BrowserWire
const STRIDE=Int32(80)
@inline header()=Ptr{Int32}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_widget_registry),Int32))))
@inline ptr(v::Int32)=Ptr{UInt8}(UInt(reinterpret(UInt32,v)))
@inline table()=ptr(unsafe_load(header(),1))
@inline word(p::Ptr{UInt8},i::Int32)=unsafe_load(Ptr{Int32}(p),i)
@inline put!(p::Ptr{UInt8},i::Int32,v::Int32)=unsafe_store!(Ptr{Int32}(p),v,i)
@inline entry(i::Int32)=table()+i*STRIDE
@inline function reset!()
    h=header();n=unsafe_load(h,2)
    for i in Int32(0):n-Int32(1)
        key=word(entry(i),Int32(1));key!=0 && BrowserWire.foreign(Val(:wire_free),Nothing,key)
    end
    unsafe_store!(h,Int32(0),2);unsafe_store!(h,Int32(0),4);nothing
end
@inline function add!(win::Int32,index::Int32)::Int32
    h=header();n=unsafe_load(h,2);cap=unsafe_load(h,3)
    n>=Int32(26_843_545) && return Int32(-1)
    if n>=cap
        cap=min(Int32(26_843_545),max(Int32(32),cap*Int32(2)));p=BrowserWire.foreign(Val(:wire_resize_slots),Int32,unsafe_load(h,1),cap*STRIDE)
        p==0 && return Int32(-1)
        unsafe_store!(h,p,1);unsafe_store!(h,cap,3)
    end
    p=entry(n);key=BrowserWire.foreign(Val(:wire_pack_text),Int32,win)
    put!(p,Int32(1),key);put!(p,Int32(2),index)
    for i in Int32(3):Int32(20);put!(p,i,Int32(0));end
    unsafe_store!(h,n+Int32(1),2);return n
end
@inline function setslot!(row::Int32,field::Int32,id::Int32)
    row>=0 && put!(entry(row),field+Int32(2),id);nothing
end
@inline function slot(row::Int32,field::Int32)::Int32
    0<=row<unsafe_load(header(),2) || return Int32(0)
    1<=field<=18 || return Int32(0)
    word(entry(row),field+Int32(2))
end
@inline function window(row::Int32)::Int32
    return BrowserWire.foreign(Val(:wire_copy_text),Int32,word(entry(row),Int32(1)))
end
@inline index(row::Int32)=word(entry(row),Int32(2))
@inline function same(a::Int32,b::Int32)::Bool
    a==0 && return false
    pa=ptr(a);pb=ptr(b);n=unsafe_load(Ptr{Int32}(pa));n==unsafe_load(Ptr{Int32}(pb)) || return false
    aa=Ptr{UInt16}(pa+4);bb=Ptr{UInt16}(pb+4)
    for i in Int32(1):n;unsafe_load(aa,i)==unsafe_load(bb,i) || return false;end
    return true
end
@inline function find(win::Int32,index::Int32)::Int32
    key=BrowserWire.foreign(Val(:wire_pack_text),Int32,win);h=header();n=unsafe_load(h,2);base=unsafe_load(h,4)-Int32(1);result=Int32(-1)
    if base<0 || base>=n || !same(word(entry(base),Int32(1)),key)
        base=Int32(-1)
        for i in Int32(0):n-Int32(1)
            p=entry(i)
            if word(p,Int32(2))==0 && same(word(p,Int32(1)),key);base=i;break;end
        end
        unsafe_store!(h,base+Int32(1),4)
    end
    candidate=base+index
    if base>=0 && 0<=candidate<n
        p=entry(candidate)
        word(p,Int32(2))==index && same(word(p,Int32(1)),key) && (result=candidate)
    end
    BrowserWire.foreign(Val(:wire_free),Nothing,key);return result
end
end
