"""Allocation-free retained UTF-16 text state for native Julia and Wasm.

Offsets are zero-based UTF-16 code units, matching browser text/IME events.
The caller owns a buffer of `portable_text_bytes(capacity)` bytes and supplies
validated platform selections and grapheme boundaries. No browser object is
part of the model. Sixty-four bounded undo and redo marks retain text and selection.
Composition updates remain provisional until commit; cancellation restores the
original value and selection. Edits that exceed capacity leave state unchanged.
"""
const PORTABLE_TEXT_HEADER = Int32(544)
const PORTABLE_TEXT_HISTORY = Int32(64)
const PORTABLE_TEXT_BUFFERS = Int32(4)
@inline pt_pool_capacity(capacity::Int32) = min(Int32(4_194_304),capacity*PORTABLE_TEXT_HISTORY)
@inline pt_bytes(capacity::Int32) = PORTABLE_TEXT_HEADER*Int32(4) + (Int32(2)*capacity+Int32(2)*pt_pool_capacity(capacity))*Int32(2)
portable_text_bytes(capacity::Integer) = Int(pt_bytes(Int32(capacity)))
@inline pt_i(p::Ptr{UInt8},i::Int32)=unsafe_load(Ptr{Int32}(p),Int(i))
@inline pt_set!(p::Ptr{UInt8},i::Int32,v::Int32)=unsafe_store!(Ptr{Int32}(p),v,Int(i))
@inline function pt_buffer(p::Ptr{UInt8},slot::Int32)
    capacity=pt_i(p,Int32(9));pool=pt_pool_capacity(capacity)
    off=slot==0 ? Int32(0) : slot==1 ? capacity : slot==2 ? Int32(2)*capacity : Int32(2)*capacity+pool
    Ptr{UInt16}(p+Int(PORTABLE_TEXT_HEADER)*4+Int(off)*2)
end
@inline function pt_copy!(dst::Ptr{UInt16},src::Ptr{UInt16},n::Int32)
    i=Int32(1)
    while i<=n; unsafe_store!(dst,unsafe_load(src,Int(i)),Int(i)); i+=Int32(1); end
    nothing
end
"""Initialize an empty text model in a sufficiently large caller-owned buffer."""
@inline function portable_text_init!(p::Ptr{UInt8},capacity::Int32,multiline::Int32)::Int32
    (capacity<=0 || capacity>1_000_000) && return Int32(0)
    i=Int32(1)
    while i<=PORTABLE_TEXT_HEADER; pt_set!(p,i,Int32(0)); i+=Int32(1); end
    pt_set!(p,Int32(9),capacity); pt_set!(p,Int32(10),multiline!=0 ? Int32(1) : Int32(0)); return Int32(1)
end
@inline function pt_meta(undo::Bool,index::Int32)
    (undo ? Int32(17) : Int32(273))+(index-Int32(1))*Int32(4)
end
@inline pt_slot(undo::Bool) = undo ? Int32(2) : Int32(3)
@inline function pt_utf8_units(source::Ptr{UInt16},len::Int32)
    i=Int32(1);bytes=Int32(0)
    while i<=len
        a=unsafe_load(source,Int(i))
        if a>=0xd800 && a<=0xdbff && i<len && unsafe_load(source,Int(i+Int32(1)))>=0xdc00 && unsafe_load(source,Int(i+Int32(1)))<=0xdfff
            bytes+=Int32(4);i+=Int32(2)
        else
            bytes+=a<0x80 ? Int32(1) : a<0x800 ? Int32(2) : Int32(3);i+=Int32(1)
        end
    end
    bytes
end
@inline function pt_push!(p::Ptr{UInt8},undo::Bool,source::Ptr{UInt16},len::Int32,anchor::Int32,caret::Int32)
    countslot=undo ? Int32(7) : Int32(8); n=pt_i(p,countslot);pool=pt_buffer(p,pt_slot(undo));poolcap=pt_pool_capacity(pt_i(p,Int32(9)))
    used=Int32(0);total=pt_i(p,undo ? Int32(14) : Int32(15))
    if n>0;m=pt_meta(undo,n);used=pt_i(p,m+Int32(3))+pt_i(p,m);end
    bytes=pt_utf8_units(source,len)
    while n>0 && (n>=PORTABLE_TEXT_HISTORY || used+len>poolcap || total+bytes>Int32(4_194_304))
        first=pt_meta(undo,Int32(1));removed=pt_i(p,first);total-=pt_utf8_units(pool,removed)
        i=Int32(1)
        while i<=used-removed
            unsafe_store!(pool,unsafe_load(pool,Int(i+removed)),Int(i));i+=Int32(1)
        end
        i=Int32(1)
        while i<n
            a=pt_meta(undo,i);b=pt_meta(undo,i+Int32(1));j=Int32(0)
            while j<Int32(4);pt_set!(p,a+j,pt_i(p,b+j));j+=Int32(1);end
            pt_set!(p,a+Int32(3),pt_i(p,a+Int32(3))-removed);i+=Int32(1)
        end
        used-=removed;n-=Int32(1)
    end
    n+=Int32(1);m=pt_meta(undo,n);pt_copy!(pool+Int(used)*2,source,len)
    pt_set!(p,m,len);pt_set!(p,m+Int32(1),anchor);pt_set!(p,m+Int32(2),caret);pt_set!(p,m+Int32(3),used)
    pt_set!(p,countslot,n);pt_set!(p,undo ? Int32(14) : Int32(15),total+bytes);nothing
end
@inline function pt_checkpoint!(p::Ptr{UInt8})
    pt_push!(p,true,pt_buffer(p,Int32(0)),pt_i(p,Int32(1)),pt_i(p,Int32(2)),pt_i(p,Int32(3)))
    pt_set!(p,Int32(8),Int32(0));pt_set!(p,Int32(15),Int32(0)); nothing
end
"""Set a valid UTF-16 selection; caller chooses any desired grapheme snapping."""
@inline function portable_text_select!(p::Ptr{UInt8},anchor::Int32,caret::Int32)::Int32
    n=pt_i(p,Int32(1)); (anchor<0 || caret<0 || anchor>n || caret>n) && return Int32(0)
    pt_set!(p,Int32(2),anchor); pt_set!(p,Int32(3),caret); return Int32(1)
end
@inline function pt_replace!(p::Ptr{UInt8},start::Int32,stop::Int32,source::Ptr{UInt16},count::Int32)
    n=pt_i(p,Int32(1)); capacity=pt_i(p,Int32(9))
    (start<0 || stop<start || stop>n || count<0 || count>capacity-(n-(stop-start))) && return Int32(0)
    data=pt_buffer(p,Int32(0)); diff=count-(stop-start)
    if diff>0
        i=n
        while i>stop; unsafe_store!(data,unsafe_load(data,Int(i)),Int(i+diff)); i-=Int32(1); end
    elseif diff<0
        i=stop+Int32(1)
        while i<=n; unsafe_store!(data,unsafe_load(data,Int(i)),Int(i+diff)); i+=Int32(1); end
    end
    i=Int32(1)
    while i<=count; unsafe_store!(data,unsafe_load(source,Int(i)),Int(start+i)); i+=Int32(1); end
    pt_set!(p,Int32(1),n+diff); pt_set!(p,Int32(2),start+count); pt_set!(p,Int32(3),start+count); return Int32(1)
end
"""Replace selection/range and checkpoint. Source must not alias model buffers."""
@inline function portable_text_replace!(p::Ptr{UInt8},start::Int32,stop::Int32,source::Ptr{UInt16},count::Int32)::Int32
    n=pt_i(p,Int32(1)); cap=pt_i(p,Int32(9))
    (pt_i(p,Int32(6))!=0 || start<0 || stop<start || stop>n || count<0 || count>cap-(n-(stop-start))) && return Int32(0)
    pt_checkpoint!(p); return pt_replace!(p,start,stop,source,count)
end
"""Begin an IME transaction at the current selection."""
@inline function portable_text_composition_begin!(p::Ptr{UInt8})::Int32
    pt_i(p,Int32(6))!=0 && return Int32(0)
    n=pt_i(p,Int32(1)); anchor=pt_i(p,Int32(2)); caret=pt_i(p,Int32(3))
    pt_copy!(pt_buffer(p,Int32(1)),pt_buffer(p,Int32(0)),n)
    pt_set!(p,Int32(11),n);pt_set!(p,Int32(12),anchor);pt_set!(p,Int32(13),caret)
    pt_set!(p,Int32(4),min(anchor,caret));pt_set!(p,Int32(5),max(anchor,caret));pt_set!(p,Int32(6),Int32(1));return Int32(1)
end
"""Replace the provisional composition range without creating undo entries."""
@inline function portable_text_composition_update!(p::Ptr{UInt8},source::Ptr{UInt16},count::Int32)::Int32
    pt_i(p,Int32(6))==0 && return Int32(0)
    start=pt_i(p,Int32(4));stop=pt_i(p,Int32(5))
    pt_replace!(p,start,stop,source,count)==0 && return Int32(0)
    pt_set!(p,Int32(5),start+count);return Int32(1)
end
"""Commit or cancel an IME transaction. A commit is one undo step."""
@inline function portable_text_composition_end!(p::Ptr{UInt8},commit::Int32)::Int32
    pt_i(p,Int32(6))==0 && return Int32(0)
    n=pt_i(p,Int32(11)); anchor=pt_i(p,Int32(12));caret=pt_i(p,Int32(13))
    if commit!=0
        pt_push!(p,true,pt_buffer(p,Int32(1)),n,anchor,caret);pt_set!(p,Int32(8),Int32(0));pt_set!(p,Int32(15),Int32(0))
    else
        pt_copy!(pt_buffer(p,Int32(0)),pt_buffer(p,Int32(1)),n)
        pt_set!(p,Int32(1),n);pt_set!(p,Int32(2),anchor);pt_set!(p,Int32(3),caret)
    end
    pt_set!(p,Int32(6),Int32(0));return Int32(1)
end
"""Restore the most recent undo or redo snapshot with its selection."""
@inline function portable_text_history!(p::Ptr{UInt8},undo::Int32)::Int32
    pt_i(p,Int32(6))!=0 && return Int32(0)
    isundo=undo!=0;slot=isundo ? Int32(7) : Int32(8); count=pt_i(p,slot);count==0 && return Int32(0)
    pt_push!(p,!isundo,pt_buffer(p,Int32(0)),pt_i(p,Int32(1)),pt_i(p,Int32(2)),pt_i(p,Int32(3)))
    meta=pt_meta(isundo,count);n=pt_i(p,meta);offset=pt_i(p,meta+Int32(3));source=pt_buffer(p,pt_slot(isundo))+Int(offset)*2
    totalslot=isundo ? Int32(14) : Int32(15);pt_set!(p,totalslot,pt_i(p,totalslot)-pt_utf8_units(source,n))
    pt_copy!(pt_buffer(p,Int32(0)),source,n)
    pt_set!(p,Int32(1),n);pt_set!(p,Int32(2),pt_i(p,meta+Int32(1)));pt_set!(p,Int32(3),pt_i(p,meta+Int32(2)))
    pt_set!(p,slot,count-Int32(1));return Int32(1)
end
