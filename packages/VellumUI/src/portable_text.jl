"""Julia/Wasm retained text adapter and one transient browser IME surface.

The browser textarea transports platform edits and IME events only while a field
is focused; retained text, selection, composition and history live in Wasm.
"""
module PortableText
using ..BrowserWire
using ..PortableSettingsCaret
using ..PortableProperties
const P=PortableProperties
include("portable_text_model.jl")
const HEADER=Int32(13_899_000)
const SLOT_STRIDE=Int32(96)
const FOCUSED=HEADER
const EDITOR=HEADER+Int32(4)
const STATE=HEADER+Int32(8)
const INVALIDATE=HEADER+Int32(12)
const STAGE=HEADER+Int32(16)
const METRICS=HEADER+Int32(20)
const SEGMENTER=HEADER+Int32(24)
const SEEN=HEADER+Int32(28)
const REGISTRY=HEADER+Int32(32)
const REGISTRY_CAPACITY=HEADER+Int32(36)
const CANCEL=HEADER+Int32(40)
const CARET_TIMER=HEADER+Int32(44)
const CARET_VISIBLE=HEADER+Int32(48)
const INITIAL_CAPACITY=Int32(256)
const MAX_CAPACITY=Int32(1_000_000)
@inline memory()=Ptr{UInt8}(UInt(reinterpret(UInt32,workspace())))
@inline at(offset::Int32)=Ptr{Int32}(memory()+offset)
@inline get(offset::Int32)=unsafe_load(at(offset))
@inline put!(offset::Int32,v::Int32)=unsafe_store!(at(offset),v)
@inline ptr(n::Int32)=Ptr{UInt8}(UInt(reinterpret(UInt32,n)))
@inline function reserve!(id::Int32)
    cap=get(REGISTRY_CAPACITY);id<=cap && return true
    next=max(id,max(Int32(16),cap*Int32(2)));bytes=next*SLOT_STRIDE
    address=BrowserWire.foreign(Val(:wire_resize_slots),Int32,get(REGISTRY),bytes);address==0 && return false
    p=ptr(address);i=cap*SLOT_STRIDE
    while i<bytes;unsafe_store!(p,UInt8(0),Int(i)+1);i+=Int32(1);end
    put!(REGISTRY,address);put!(REGISTRY_CAPACITY,next);true
end
@inline function slot(id::Int32)
    base=reinterpret(UInt32,get(REGISTRY));origin=reinterpret(UInt32,workspace())
    return reinterpret(Int32,base-origin)+(id-Int32(1))*SLOT_STRIDE
end
@inline model(id::Int32)=ptr(get(slot(id)))
@inline function own!(offset::Int32,h::Int32)
    old=get(offset); old!=0 && release(old); put!(offset,keep(h)); nothing
end
@inline function setnum(o::Int32,k::Val,x::Float64)
    h=number(x);setprop(o,k,h);release(h);nothing
end
@inline function geometry!(p::Ptr{UInt8},index::Int32,value::Float64)
    unsafe_store!(Ptr{Float64}(p+Int(index)*8),value);nothing
end
@inline geometry(p::Ptr{UInt8},index::Int32)=unsafe_load(Ptr{Float64}(p+Int(index)*8))
@inline function managed(hit::Int32,state::Int32)::Int32
    demo=num(state,:demo);(!isfinite(demo) || demo==0) && return Int32(0)
    keyeq(hit,:key,Val(:text)) && keyeq(hit,:win,Val(:gallery)) && return Int32(1)
    keyeq(hit,:key,Val(:text)) && keyeq(hit,:win,Val(:scene)) && return Int32(2)
    keyeq(hit,:key,Val(Symbol("notes-text"))) && keyeq(hit,:win,Val(:notes)) && return Int32(3)
    keyeq(hit,:key,Val(Symbol("diagnostic-clipboard-text"))) && keyeq(hit,:win,Val(Symbol("clipboard-test"))) && return Int32(4)
    keyeq(hit,:key,Val(Symbol("app-http-url"))) && return Int32(5)
    keyeq(hit,:key,Val(Symbol("demo-layout-text"))) && return Int32(6)
    keyeq(hit,:key,Val(Symbol("demo-code"))) && return Int32(7)
    keyeq(hit,:key,Val(Symbol("demo-completion"))) && return Int32(8)
    keyeq(hit,:key,Val(Symbol("app-clock-zoom-value"))) && return Int32(9)
    keyeq(hit,:key,Val(Symbol("app-clock-width-value"))) && return Int32(10)
    keyeq(hit,:key,Val(Symbol("app-clock-depth-value"))) && return Int32(11)
    keyeq(hit,:key,Val(Symbol("app-clock-length-value"))) && return Int32(12)
    keyeq(hit,:key,Val(Symbol("app-clock-luminance-value"))) && return Int32(13)
    keyeq(hit,:key,Val(Symbol("app-clock-width-factor-value"))) && return Int32(14)
    return Int32(0)
end
@inline function owner(state::Int32,id::Int32)
    id==1 ? handle(state,Val(:gallery)) : id==2 ? handle(state,Val(:scene)) : id==4 ? handle(state,Val(:diagnostic)) : id>=6 && id<=8 ? handle(state,Val(:demos)) : keep(state)
end
@inline function value(owner::Int32,id::Int32)
    if id>=9 && id<=14
        kernel=handle(owner,Val(:clockKernel));index=number(Float64(id-Int32(9)))
        v=call_handle(kernel,Val(:get),index)
        text=id==11 ? call_handle(v,Val(:toString)) : begin
            digits=number(2.0);h=call_handle(v,Val(:toFixed),digits);release(digits);h
        end
        release(v);release(index);release(kernel);return text
    end
    id==3 ? handle(owner,Val(:notes)) : id==4 ? handle(owner,Val(:clipText)) : id==5 ? handle(owner,Val(:httpUrl)) : id==6 ? handle(owner,Val(:layoutText)) : id==7 ? handle(owner,Val(:code)) : id==8 ? handle(owner,Val(:completion)) : handle(owner,Val(:text))
end
@inline function publish!(id::Int32,h::Int32)
    id>=9 && return nothing
    s=get(STATE); s==0 && return nothing
    o=owner(s,id)
    id==3 ? setprop(o,Val(:notes),h) : id==4 ? setprop(o,Val(:clipText),h) : id==5 ? setprop(o,Val(:httpUrl),h) : id==6 ? setprop(o,Val(:layoutText),h) : id==7 ? setprop(o,Val(:code),h) : id==8 ? setprop(o,Val(:completion),h) : setprop(o,Val(:text),h)
    own!(slot(id)+Int32(4),h);release(o);nothing
end
@inline function invalidate()
    h=get(INVALIDATE); h!=0 && release(BrowserWire.invoke(h));nothing
end
@inline function cancel_caret!()
    timer=get(CARET_TIMER)
    if timer!=0
        win=global_handle(Val(:window));n=number(Float64(timer));release(call_handle(win,Val(:clearTimeout),n));release(n);release(win);put!(CARET_TIMER,Int32(0))
    end
    nothing
end
@inline function schedule_caret!()
    cancel_caret!()
    if get(FOCUSED)!=0 && PortableSettingsCaret.blink()
        win=global_handle(Val(:window));callback=module_handle(Val(:textCaretTimer));delay=number(get(CARET_VISIBLE)!=0 ? PortableSettingsCaret.on_ms() : PortableSettingsCaret.off_ms())
        result=call_handle(win,Val(:setTimeout),callback,delay);id=valueof(result)
        isfinite(id) && id>0 && id<=typemax(Int32) && put!(CARET_TIMER,Base.unsafe_trunc(Int32,id))
        release(result);release(delay);release(callback);release(win)
    end
    nothing
end
function textCaretTimer()::Int32
    put!(CARET_TIMER,Int32(0));get(FOCUSED)==0 && return Int32(0)
    put!(CARET_VISIBLE,get(CARET_VISIBLE)==0 ? Int32(1) : Int32(0));invalidate();schedule_caret!();Int32(1)
end
@inline function reset_caret!()
    put!(CARET_VISIBLE,Int32(1));schedule_caret!();nothing
end
@inline function pack(h::Int32)
    q=BrowserWire.foreign(Val(:wire_pack_text),Int32,h); p=ptr(q)
    return (q,p,unsafe_load(Ptr{Int32}(p)))
end
@inline function unpack(p::Ptr{UInt8})
    n=pt_i(p,Int32(1)); bytes=Int32(6)+Int32(2)*n
    q=BrowserWire.foreign(Val(:wire_resize_slots),Int32,Int32(0),bytes);q==0 && return Int32(2)
    dest=ptr(q);unsafe_store!(Ptr{Int32}(dest),n)
    src=pt_buffer(p,Int32(0));dst=Ptr{UInt16}(dest+4);pt_copy!(dst,src,n);unsafe_store!(dst,UInt16(0),Int(n)+1)
    h=BrowserWire.foreign(Val(:wire_copy_text),Int32,q);BrowserWire.foreign(Val(:wire_free),Nothing,q);return h
end
@inline function ensure!(id::Int32,needed::Int32)
    p=model(id);oldcap=pt_i(p,Int32(9));needed<=oldcap && return true
    needed>MAX_CAPACITY && return false
    cap=min(MAX_CAPACITY,max(needed,oldcap*Int32(2)))
    bytes=pt_bytes(cap)
    q=BrowserWire.foreign(Val(:wire_resize_slots),Int32,Int32(0),bytes);q==0 && return false
    next=ptr(q);i=Int32(1)
    while i<=PORTABLE_TEXT_HEADER;pt_set!(next,i,pt_i(p,i));i+=Int32(1);end
    pt_set!(next,Int32(9),cap);i=Int32(0)
    while i<Int32(2)
        pt_copy!(pt_buffer(next,i),pt_buffer(p,i),oldcap);i+=Int32(1)
    end
    while i<PORTABLE_TEXT_BUFFERS
        undo=i==Int32(2);count=pt_i(p,undo ? Int32(7) : Int32(8));used=Int32(0)
        if count>0;m=pt_meta(undo,count);used=pt_i(p,m)+pt_i(p,m+Int32(3));end
        pt_copy!(pt_buffer(next,i),pt_buffer(p,i),used);i+=Int32(1)
    end
    old=get(slot(id));put!(slot(id),q);BrowserWire.foreign(Val(:wire_free),Nothing,old);true
end
@inline function make!(id::Int32,h::Int32)
    data,raw,n=pack(h)
    if n>MAX_CAPACITY;BrowserWire.foreign(Val(:wire_free),Nothing,data);return false;end
    cap=max(INITIAL_CAPACITY,n)
    bytes=pt_bytes(cap)
    q=BrowserWire.foreign(Val(:wire_resize_slots),Int32,Int32(0),bytes)
    if q==0;BrowserWire.foreign(Val(:wire_free),Nothing,data);return false;end
    off=slot(id);put!(off,q);p=ptr(q);portable_text_init!(p,cap,(id==3 || id==7 || id==8) ? Int32(1) : Int32(0))
    pt_copy!(pt_buffer(p,Int32(0)),Ptr{UInt16}(raw+4),n);pt_set!(p,Int32(1),n);pt_set!(p,Int32(2),n);pt_set!(p,Int32(3),n)
    BrowserWire.foreign(Val(:wire_free),Nothing,data);own!(off+Int32(4),h);return true
end
@inline function sync!(state::Int32)
    put!(SEEN,get(SEEN)+Int32(1))
    reserve!(Int32(14)) || return nothing
    own!(STATE,state); sched=handle(state,Val(:diagnosticInvalidate));own!(INVALIDATE,sched);release(sched)
    id=Int32(1)
    while id<=14
        if id>=9
            k=handle(state,Val(:clockKernel));available=k!=2 && k!=4;release(k)
            if !keyeq(state,:app,Val(:clock)) || !available || get(FOCUSED)==id
                id+=Int32(1);continue
            end
        end
        o=owner(state,id);h=value(o,id);off=slot(id)
        if get(off)==0
            make!(id,h)
        else
            last=get(off+Int32(4));same=BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,h,last)!=0
            if !same
                q,raw,n=pack(h)
                if ensure!(id,n)
                    p=model(id)
                    pt_copy!(pt_buffer(p,Int32(0)),Ptr{UInt16}(raw+4),n);pt_set!(p,Int32(1),n)
                    pt_set!(p,Int32(2),min(pt_i(p,Int32(2)),n));pt_set!(p,Int32(3),min(pt_i(p,Int32(3)),n))
                    pt_set!(p,Int32(6),Int32(0));pt_set!(p,Int32(7),Int32(0));pt_set!(p,Int32(8),Int32(0));pt_set!(p,Int32(14),Int32(0));pt_set!(p,Int32(15),Int32(0));own!(off+Int32(4),h)
                    get(FOCUSED)==id && get(EDITOR)!=0 && render_editor!(p,get(EDITOR))
                end
                BrowserWire.foreign(Val(:wire_free),Nothing,q)
            end
        end
        release(h);release(o);id+=Int32(1)
    end
    nothing
end
@inline function capture!(hit::Int32,id::Int32)
    put!(slot(id)+Int32(8),get(SEEN))
    base=memory()+slot(id)+Int32(16)
    geometry!(base,Int32(0),num(hit,:x));geometry!(base,Int32(1),num(hit,:y))
    geometry!(base,Int32(2),num(hit,:w));geometry!(base,Int32(3),num(hit,:h))
    tx=num(hit,:textX);tt=num(hit,:textTop);baseline=num(hit,:textBaseline);line=num(hit,:lineHeight);size=num(hit,:textSize)
    if id>=4
        isfinite(tx) || (tx=num(hit,:x)+5.0)
        isfinite(baseline) || (baseline=num(hit,:y)+(id==6 ? 17.0 : id==7 || id==8 ? 18.0 : id>=9 ? 15.0 : 19.0))
        isfinite(size) || (size=id>=6 && id<=8 ? 12.0 : 13.0)
        isfinite(line) || (line=id>=6 && id<=8 ? 17.0 : 18.0)
    end
    geometry!(base,Int32(4),tx);geometry!(base,Int32(5),tt);geometry!(base,Int32(6),baseline);geometry!(base,Int32(7),line)
    s=get(STATE);scale=s==0 ? 100.0 : num(s,:fontScale);isfinite(scale) || (scale=100.0)
    geometry!(base,Int32(8),size*scale/100.0)
    nothing
end
@inline function selection!(p::Ptr{UInt8},el::Int32)
    a=num(el,:selectionStart);b=num(el,:selectionEnd)
    if isfinite(a) && isfinite(b)
        lo=Base.unsafe_trunc(Int32,a);hi=Base.unsafe_trunc(Int32,b)
        direction=handle(el,Val(:selectionDirection));back=str(Val(:backward));reversed=BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,direction,back)!=0
        release(direction);release(back);portable_text_select!(p,reversed ? hi : lo,reversed ? lo : hi)
    end
    nothing
end
@inline function render_editor!(p::Ptr{UInt8},el::Int32)
    h=unpack(p);setprop(el,Val(:value),h);release(h)
    a=pt_i(p,Int32(2));b=pt_i(p,Int32(3));lo=number(Float64(min(a,b)));hi=number(Float64(max(a,b)))
    direction=str(a>b ? Val(:backward) : Val(:forward));release(call_handle(el,Val(:setSelectionRange),lo,hi,direction))
    release(direction);release(hi);release(lo);nothing
end
@inline function changed!(id::Int32)
    h=unpack(model(id))
    if id==15
        callback=module_handle(Val(:pickerTextCommit));release(BrowserWire.invoke(callback,h));release(callback)
    elseif id!=16
        publish!(id,h)
    end
    release(h);invalidate();nothing
end
@inline function commit_number!(id::Int32)
    9<=id<=14 || return nothing
    p=model(id);pt_i(p,Int32(1))==0 && return nothing
    h=unpack(p);value=valueof(h);release(h)
    isfinite(value) || return nothing
    slotid=id-Int32(9);hi=slotid==1 ? 5.0 : slotid==2 ? 14.0 : 1.0;step=slotid==2 ? 1.0 : 0.01
    value=clamp(floor(clamp(value,0.0,hi)/step+0.5)*step,0.0,hi)
    state=get(STATE);state==0 && return nothing
    kernel=handle(state,Val(:clockKernel));index=number(Float64(slotid));v=number(value)
    release(call_handle(kernel,Val(:set),index,v));release(v);release(index);release(kernel)
    invalidate();nothing
end
@inline function apply_editor!(id::Int32,el::Int32)
    h=handle(el,Val(:value));q,raw,n=pack(h)
    if !ensure!(id,n)
        render_editor!(model(id),el);BrowserWire.foreign(Val(:wire_free),Nothing,q);release(h);return nothing
    end
    p=model(id);incoming=Ptr{UInt16}(raw+4);old=pt_buffer(p,Int32(0));prior=pt_i(p,Int32(1))
    prefix=Int32(0)
    while prefix<prior && prefix<n && unsafe_load(old,Int(prefix)+1)==unsafe_load(incoming,Int(prefix)+1);prefix+=Int32(1);end
    suffix=Int32(0)
    while suffix<prior-prefix && suffix<n-prefix && unsafe_load(old,Int(prior-suffix))==unsafe_load(incoming,Int(n-suffix));suffix+=Int32(1);end
    if prefix!=prior || prefix!=n
        ok=Int32(0)
        if pt_i(p,Int32(6))!=0
            a=pt_i(p,Int32(4));b=pt_i(p,Int32(5));inserted=n-(prior-(b-a))
            if inserted>=0 && a+inserted<=n
                ok=portable_text_composition_update!(p,incoming+Int(a)*2,inserted)
            end
        else
            ok=portable_text_replace!(p,prefix,prior-suffix,incoming+Int(prefix)*2,n-prefix-suffix)
        end
        if ok!=0; changed!(id); else; render_editor!(p,el); end
    end
    selection!(p,el);BrowserWire.foreign(Val(:wire_free),Nothing,q);release(h);nothing
end
@inline function focus_canvas!()
    stage=get(STAGE);stage==0 && return nothing
    selector=str(Val(:canvas));canvas=call_handle(stage,Val(:querySelector),selector);release(selector)
    if canvas>4
        release(call_handle(canvas,Val(:focus)))
    end
    release(canvas);return nothing
end
"""Synchronous platform event entry; all durable edits are copied into Wasm."""
function textPlatformEvent(event::Int32)::Int32
    id=get(FOCUSED);el=get(EDITOR);(id<1 || id>16 || el==0) && return Int32(0)
    p=model(id)
    if id==16 && (keyeq(event,:type,Val(:keydown)) || keyeq(event,:type,Val(:keyup)))
        call_method(event,:stopPropagation)
    end
    !keyeq(event,:type,Val(:blur)) && reset_caret!()
    if keyeq(event,:type,Val(:blur))
        close!();invalidate()
    elseif keyeq(event,:type,Val(:compositionstart))
        selection!(p,el);portable_text_composition_begin!(p)
    elseif keyeq(event,:type,Val(:compositionend))
        apply_editor!(id,el);portable_text_composition_end!(p,Int32(1));changed!(id)
    elseif keyeq(event,:type,Val(:input))
        apply_editor!(id,el);commit_number!(id)
    elseif keyeq(event,:type,Val(:select)) || keyeq(event,:type,Val(:keyup))
        selection!(p,el);invalidate()
    elseif keyeq(event,:type,Val(:keydown))
        key=num(event,:keyCode);ctrl=num(event,:ctrlKey);meta=num(event,:metaKey);shift=num(event,:shiftKey)
        if isfinite(key) && key==27 && 9<=id<=15
            put!(CANCEL,Int32(1));call_method(event,:preventDefault);close!();id==15 && focus_canvas!();invalidate()
        elseif isfinite(key) && key==13 && 9<=id<=15
            call_method(event,:preventDefault);close!();id==15 && focus_canvas!();invalidate()
        elseif isfinite(key) && key==13 && id!=3 && id!=7 && id!=8
            call_method(event,:preventDefault)
        elseif isfinite(key) && (key==90 || key==89) && ((isfinite(ctrl) && ctrl!=0) || (isfinite(meta) && meta!=0))
            undo=key==90 && !(isfinite(shift) && shift!=0)
            portable_text_history!(p,undo ? Int32(1) : Int32(0));render_editor!(p,el);changed!(id);call_method(event,:preventDefault)
        end
    end
    return Int32(1)
end
@inline function close!()
    cancel_caret!()
    el=get(EDITOR); id=get(FOCUSED)
    if el!=0
        put!(EDITOR,Int32(0));put!(FOCUSED,Int32(0))
        9<=id<=14 && get(CANCEL)==0 && commit_number!(id)
        put!(CANCEL,Int32(0))
        if id>=1 && id<=16
            p=model(id)
            if pt_i(p,Int32(6))!=0;portable_text_composition_end!(p,Int32(0));changed!(id);end
        end
        release(call_handle(el,Val(:remove)));release(el)
    end
    nothing
end
@inline function listen!(el::Int32,name::Val,callback::Int32)
    s=str(name);release(call_handle(el,Val(:addEventListener),s,callback));release(s);nothing
end
@inline function substring(p::Ptr{UInt8},start::Int32,n::Int32)
    q=BrowserWire.foreign(Val(:wire_resize_slots),Int32,Int32(0),Int32(6)+Int32(2)*n)
    q==0 && return Int32(2)
    dst=ptr(q);unsafe_store!(Ptr{Int32}(dst),n);pt_copy!(Ptr{UInt16}(dst+4),pt_buffer(p,Int32(0))+Int(start)*2,n)
    unsafe_store!(Ptr{UInt16}(dst+4),UInt16(0),Int(n)+1)
    h=BrowserWire.foreign(Val(:wire_copy_text),Int32,q);BrowserWire.foreign(Val(:wire_free),Nothing,q);h
end
@inline function context(stage::Int32)
    ctx=get(METRICS);ctx!=0 && return ctx
    doc=handle(stage,Val(:ownerDocument));tag=str(Val(:canvas));canvas=call_handle(doc,Val(:createElement),tag);release(tag);release(doc)
    kind=str(Val(Symbol("2d")));ctx=call_handle(canvas,Val(:getContext),kind);release(kind);release(canvas)
    put!(METRICS,keep(ctx));release(ctx);return get(METRICS)
end
@inline function font!(ctx::Int32,size::Float64)
    state=get(STATE)
    mono=get(FOCUSED)==7 || get(FOCUSED)==8
    if state!=0
        scale=P.number_at(mono ? Int32(105) : Int32(104))
        isfinite(scale) && scale>0 && (size*=scale)
    end
    n=number(size);digits=call_handle(n,Val(:toString));suffix=mono ? str(Val(Symbol("px VellumMono, VellumView"))) : str(Val(Symbol("px VellumView")))
    font=call_handle(digits,Val(:concat),suffix);setprop(ctx,Val(:font),font)
    release(font);release(suffix);release(digits);release(n);nothing
end
@inline whitespace_kind(c::UInt16,thin::Float64,tab::Float64)::Int32 = (c==0x202f || c==0x2009) && thin>0 ? Int32(1) : c==0x0009 && tab>0 ? Int32(2) : Int32(0)
@inline function measured(ctx::Int32,p::Ptr{UInt8},start::Int32,n::Int32)
    mono=get(FOCUSED)==7 || get(FOCUSED)==8
    thin=P.number_at(mono ? Int32(204) : Int32(202));tab=P.number_at(mono ? Int32(205) : Int32(203))
    isfinite(thin) && thin>0 || (thin=0.0);isfinite(tab) && tab>0 || (tab=0.0)
    if thin>0 || tab>0
        data=pt_buffer(p,Int32(0));last=start+n;cursor=start;width=0.0
        while cursor<last
            c=unsafe_load(data,Int(cursor)+1)
            special=whitespace_kind(c,thin,tab)
            stop=cursor+Int32(1)
            while stop<last
                c=unsafe_load(data,Int(stop)+1)
                next=whitespace_kind(c,thin,tab)
                next==special || break
                stop+=Int32(1)
            end
            s=special==0 ? substring(p,cursor,stop-cursor) : str(Val(Symbol(" ")))
            metrics=call_handle(ctx,Val(:measureText),s);part=num(metrics,:width);release(metrics);release(s)
            isfinite(part) && part>=0 && (width+=part*(special==0 ? 1.0 : Float64(stop-cursor)*(special==1 ? thin : tab)))
            cursor=stop
        end
        return width
    end
    s=substring(p,start,n);metrics=call_handle(ctx,Val(:measureText),s);width=num(metrics,:width);release(metrics);release(s)
    isfinite(width) ? width : 0.0
end
@inline function rect!(ops::Int32,x::Float64,y::Float64,w::Float64,h::Float64,color::Float64)
    o=global_handle(Val(:Object));r=BrowserWire.invoke(o);release(o)
    setnum(r,Val(:x),x);setnum(r,Val(:y),y);setnum(r,Val(:w),w);setnum(r,Val(:h),h);setnum(r,Val(:color),color)
    empty=str(Val(Symbol("")));setprop(r,Val(:text),empty);release(empty)
    setnum(r,Val(:tx),0.0);setnum(r,Val(:ty),0.0);setnum(r,Val(:px),1.0);setnum(r,Val(:ink),color)
    setnum(r,Val(:limit),0.0);setnum(r,Val(:mono),0.0);setnum(r,Val(:shadow),0.0);setnum(r,Val(:roundflag),0.0)
    setnum(r,Val(:cx),0.0);setnum(r,Val(:cy),0.0);setnum(r,Val(:cw),0.0);setnum(r,Val(:ch),0.0)
    release(call_handle(ops,Val(:push),r));release(r);nothing
end
@inline function textop!(ops::Int32,text::Int32,x::Float64,baseline::Float64,size::Float64,limit::Float64,ink::Float64)
    o=global_handle(Val(:Object));r=BrowserWire.invoke(o);release(o)
    setnum(r,Val(:x),0.0);setnum(r,Val(:y),0.0);setnum(r,Val(:w),0.0);setnum(r,Val(:h),0.0);setnum(r,Val(:color),0.0)
    setprop(r,Val(:text),text);setnum(r,Val(:tx),x);setnum(r,Val(:ty),baseline);setnum(r,Val(:px),size);setnum(r,Val(:ink),ink)
    setnum(r,Val(:limit),limit);setnum(r,Val(:mono),(get(FOCUSED)==7 || get(FOCUSED)==8) ? 1.0 : 0.0);setnum(r,Val(:shadow),0.0);setnum(r,Val(:roundflag),0.0)
    setnum(r,Val(:cx),0.0);setnum(r,Val(:cy),0.0);setnum(r,Val(:cw),0.0);setnum(r,Val(:ch),0.0)
    release(call_handle(ops,Val(:push),r));release(r);nothing
end
@inline function paint!(scene::Int32)
    id=get(FOCUSED);stage=get(STAGE);(id<1 || id>16 || stage==0) && return nothing
    if get(slot(id)+Int32(8))!=get(SEEN);close!();return nothing;end
    p=model(id);base=memory()+slot(id)+Int32(16)
    left=geometry(base,Int32(0));top=geometry(base,Int32(1));w=geometry(base,Int32(2));h=geometry(base,Int32(3))
    x=geometry(base,Int32(4));texttop=geometry(base,Int32(5));baseline=geometry(base,Int32(6));lineheight=geometry(base,Int32(7));size=geometry(base,Int32(8))
    (!isfinite(x) || !isfinite(size) || size<=0 || w<=0 || h<=0) && return nothing
    isfinite(lineheight) && lineheight>0 || (lineheight=size*1.4)
    isfinite(baseline) || (baseline=(isfinite(texttop) ? texttop : top)+lineheight)
    ctx=context(stage);font!(ctx,size);ops=handle(scene,Val(:ops));data=pt_buffer(p,Int32(0));n=pt_i(p,Int32(1))
    if id>=9
        state=get(STATE);dark=state!=0 && keyeq(state,:theme,Val(:dark))
        if id==16 && state!=0 && keyeq(state,:theme,Val(:system))
            win=global_handle(Val(:window));query=str(Val(Symbol("(prefers-color-scheme: dark)")));match=call_handle(win,Val(:matchMedia),query)
            dark=num(match,:matches)!=0.0;release(match);release(query);release(win)
        end
        rect!(ops,left,top,w,h,id==16 ? (dark ? 2236962.0 : 16777215.0) : (dark ? 4539717.0 : 15000804.0))
        draft=unpack(p);textop!(ops,draft,x,baseline,size,max(0.0,left+w-x),dark ? 15066597.0 : 3355443.0);release(draft)
    end
    anchor=pt_i(p,Int32(2));caret=pt_i(p,Int32(3));selmin=min(anchor,caret);selmax=max(anchor,caret)
    start=Int32(0);row=Int32(0)
    while start<=n
        stop=start
        while stop<n && unsafe_load(data,Int(stop)+1)!=UInt16(10);stop+=Int32(1);end
        yy=baseline+Float64(row)*lineheight-size
        lo=max(start,selmin);hi=min(stop,selmax)
        if hi>lo && yy<top+h && yy+size>top
            xx=x+measured(ctx,p,start,lo-start);ww=measured(ctx,p,lo,hi-lo)
            l=max(left,xx);r=min(left+w,xx+ww);t=max(top,yy);b=min(top+h,yy+size)
            if r>l && b>t
                rect!(ops,l,t,r-l,b-t,5023484.0)
                if xx>=left && yy>=top && yy+size<=top+h
                    selected=substring(p,lo,hi-lo);textop!(ops,selected,xx,baseline+Float64(row)*lineheight,size,max(0.0,left+w-xx),16777215.0);release(selected)
                end
            end
        end
        if pt_i(p,Int32(6))!=0
            ca=max(start,pt_i(p,Int32(4)));cb=min(stop,pt_i(p,Int32(5)))
            if cb>ca
                xx=x+measured(ctx,p,start,ca-start);ww=measured(ctx,p,ca,cb-ca)
                l=max(left,xx);r=min(left+w,xx+ww);underline=baseline+Float64(row)*lineheight+1.0
                r>l && underline>=top && underline<top+h && rect!(ops,l,underline,r-l,1.0,5000268.0)
            end
        end
        if (!PortableSettingsCaret.blink() || get(CARET_VISIBLE)!=0) && caret>=start && caret<=stop && yy<top+h && yy+size>top
            xx=x+measured(ctx,p,start,caret-start); t=max(top,yy);b=min(top+h,yy+size)
            xx>=left && xx<left+w && b>t && rect!(ops,xx,t,min(PortableSettingsCaret.width(),left+w-xx),b-t,PortableSettingsCaret.color())
        end
        stop>=n && break
        start=stop+Int32(1);row+=Int32(1)
    end
    release(ops);nothing
end
# Intl.Segmenter is a browser Unicode service. It may use a different Unicode
# version than Julia's native Unicode.graphemes; boundaries are consumed here
# and never become a browser-owned editing model.
@inline function segmenter()
    saved=get(SEGMENTER);saved!=0 && return saved
    intl=global_handle(Val(:Intl));intl==2 && (put!(SEGMENTER,Int32(-1));return Int32(-1))
    constructor=handle(intl,Val(:Segmenter));release(intl)
    typ=BrowserWire.foreign(Val(:_emval_typeof),Int32,constructor);name=str(Val(:function))
    valid=BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,typ,name)!=0;release(typ);release(name)
    if !valid;release(constructor);put!(SEGMENTER,Int32(-1));return Int32(-1);end
    object=global_handle(Val(:Object));options=BrowserWire.invoke(object);release(object)
    kind=str(Val(:grapheme));setprop(options,Val(:granularity),kind);release(kind)
    arr=global_handle(Val(:Array));locale=str(Val(:und));args=call_handle(arr,Val(:of),locale,options);release(locale);release(options);release(arr)
    reflect=global_handle(Val(:Reflect));result=call_handle(reflect,Val(:construct),constructor,args)
    release(reflect);release(args);release(constructor);put!(SEGMENTER,keep(result));release(result);return get(SEGMENTER)
end
@inline function snap(p::Ptr{UInt8},position::Int32)
    n=pt_i(p,Int32(1));(position<=0 || position>=n) && return clamp(position,Int32(0),n)
    seg=segmenter();seg<0 && return position
    text=unpack(p);iter=call_handle(seg,Val(:segment),text);release(text)
    array=global_handle(Val(:Array));segments=call_handle(array,Val(:from),iter);release(iter);release(array)
    count=Base.unsafe_trunc(Int32,num(segments,:length));i=Int32(0);best=Int32(0)
    while i<count
        key=number(Float64(i));item=BrowserWire.foreign(Val(:_emval_get_property),Int32,segments,key);release(key)
        index=num(item,:index);release(item)
        if isfinite(index) && index<=Float64(position);best=Base.unsafe_trunc(Int32,index);else;break;end
        i+=Int32(1)
    end
    release(segments);return best
end
@inline function place!(id::Int32,x::Float64,y::Float64,extend::Bool)
    p=model(id);stage=get(STAGE);base=memory()+slot(id)+Int32(16)
    startx=geometry(base,Int32(4));top=geometry(base,Int32(5));height=geometry(base,Int32(7));size=geometry(base,Int32(8))
    (!isfinite(x) || !isfinite(y) || !isfinite(startx) || !isfinite(size) || size<=0) && return nothing
    isfinite(height) && height>0 || (height=size*1.4);isfinite(top) || (top=geometry(base,Int32(1)))
    wanted=max(Int32(0),Base.unsafe_trunc(Int32,max(0.0,floor((y-top)/height))))
    data=pt_buffer(p,Int32(0));n=pt_i(p,Int32(1));start=Int32(0);row=Int32(0)
    while start<n && row<wanted
        if unsafe_load(data,Int(start)+1)==UInt16(10);row+=Int32(1);end
        start+=Int32(1)
    end
    stop=start
    while stop<n && unsafe_load(data,Int(stop)+1)!=UInt16(10);stop+=Int32(1);end
    ctx=context(stage);font!(ctx,size);lo=Int32(0);hi=stop-start;target=max(0.0,x-startx)
    while lo<hi
        mid=(lo+hi+Int32(1))>>1
        if measured(ctx,p,start,mid)<=target;lo=mid;else;hi=mid-Int32(1);end
    end
    pos=start+lo
    if pos>start && pos<stop && unsafe_load(data,Int(pos))>=0xd800 && unsafe_load(data,Int(pos))<=0xdbff && unsafe_load(data,Int(pos)+1)>=0xdc00 && unsafe_load(data,Int(pos)+1)<=0xdfff
        pos-=Int32(1)
    end
    pos=snap(p,pos)
    anchor=extend ? pt_i(p,Int32(2)) : pos;portable_text_select!(p,anchor,pos)
    el=get(EDITOR);el!=0 && render_editor!(p,el);invalidate();nothing
end
@inline drag!(x::Float64,y::Float64)=get(FOCUSED)!=0 ? place!(get(FOCUSED),x,y,true) : nothing
"""Prepare the transient numeric editor for a picker channel."""
@inline function prepare_picker!(value::Float64,linear::Bool,state::Int32,invalidate_handle::Int32,x::Float64,y::Float64,w::Float64,h::Float64)
    close!();reserve!(Int32(15)) || return false
    own!(STATE,state);own!(INVALIDATE,invalidate_handle)
    off=slot(Int32(15));old=get(off)
    if old!=0
        BrowserWire.foreign(Val(:wire_free),Nothing,old);put!(off,Int32(0))
    end
    v=number(value);digits=number(3.0);text=linear ? call_handle(v,Val(:toFixed),digits) : call_handle(v,Val(:toString))
    ok=make!(Int32(15),text);release(text);release(digits);release(v)
    ok || return false
    put!(off+Int32(8),get(SEEN));base=memory()+off+Int32(16)
    geometry!(base,Int32(0),x);geometry!(base,Int32(1),y);geometry!(base,Int32(2),w);geometry!(base,Int32(3),h)
    geometry!(base,Int32(4),x+5.0);geometry!(base,Int32(5),y+2.0);geometry!(base,Int32(6),y+15.0)
    geometry!(base,Int32(7),18.0);geometry!(base,Int32(8),13.0)
    return true
end
@inline function prepare_modal!(state::Int32,x::Float64,y::Float64,w::Float64,h::Float64)
    reserve!(Int32(16)) || return false
    own!(STATE,state);off=slot(Int32(16))
    if get(off)==0
        text=str(Val(Symbol("John Doe")));ok=make!(Int32(16),text);release(text);ok || return false
    end
    modal_geometry!(x,y,w,h);return true
end
@inline function modal_geometry!(x::Float64,y::Float64,w::Float64,h::Float64)
    off=slot(Int32(16));put!(off+Int32(8),get(SEEN));base=memory()+off+Int32(16)
    geometry!(base,Int32(0),x);geometry!(base,Int32(1),y);geometry!(base,Int32(2),w);geometry!(base,Int32(3),h)
    z=h/20.0;geometry!(base,Int32(4),x+5.0*z);geometry!(base,Int32(5),y+2.0*z);geometry!(base,Int32(6),y+16.0*z)
    geometry!(base,Int32(7),18.0*z);geometry!(base,Int32(8),13.0*z);nothing
end
"""Focus a field with one transient textarea; `x`,`y` are stage coordinates."""
@inline function start!(id::Int32,stage::Int32,x::Float64,y::Float64)
    (id<1 || id>16 || get(slot(id))==0) && return false
    close!();doc=handle(stage,Val(:ownerDocument));name=str(Val(:textarea));el=call_handle(doc,Val(:createElement),name);release(name);release(doc)
    style=handle(el,Val(:style));absolute=str(Val(:absolute));setprop(style,Val(:position),absolute);release(absolute)
    zero=str(Val(Symbol("0")));setprop(style,Val(:opacity),zero);release(zero)
    none=str(Val(:none));setprop(style,Val(:pointerEvents),none);release(none)
    base=memory()+slot(id)+Int32(16)
    fieldleft=geometry(base,Int32(0));fieldtop=geometry(base,Int32(1));tx=geometry(base,Int32(4));texttop=geometry(base,Int32(5));baseline=geometry(base,Int32(6));size=geometry(base,Int32(8));line=geometry(base,Int32(7))
    isfinite(tx) || (tx=fieldleft);isfinite(size) && size>0 || (size=13.0);isfinite(line) && line>0 || (line=size*1.4)
    isfinite(texttop) || (texttop=isfinite(baseline) ? baseline-size : fieldtop)
    ctx=context(stage);font!(ctx,size);font=handle(ctx,Val(:font));setprop(style,Val(:font),font);release(font)
    zero=str(Val(Symbol("0px")));setprop(style,Val(:padding),zero);setprop(style,Val(:borderWidth),zero);release(zero)
    left=number(tx);top=number(texttop);width=number(max(1.0,geometry(base,Int32(2))-(tx-fieldleft)));height=number(geometry(base,Int32(3)));linevalue=number(line);suffix=str(Val(Symbol("px")))
    a=call_handle(left,Val(:toString));b=call_handle(top,Val(:toString));c=call_handle(width,Val(:toString));d=call_handle(height,Val(:toString));e=call_handle(linevalue,Val(:toString))
    la=call_handle(a,Val(:concat),suffix);tb=call_handle(b,Val(:concat),suffix);wc=call_handle(c,Val(:concat),suffix);hd=call_handle(d,Val(:concat),suffix);lh=call_handle(e,Val(:concat),suffix)
    setprop(style,Val(:left),la);setprop(style,Val(:top),tb);setprop(style,Val(:width),wc);setprop(style,Val(:height),hd);setprop(style,Val(:lineHeight),lh)
    release(lh);release(hd);release(wc);release(tb);release(la);release(e);release(d);release(c);release(b);release(a);release(suffix);release(linevalue);release(height);release(width);release(top);release(left);release(style)
    off=str(Val(:off));setprop(el,Val(:autocomplete),off);setprop(el,Val(:wrap),off);release(off)
    if id==15
        mode=str(Val(:decimal));setprop(el,Val(:inputMode),mode);release(mode)
    end
    label=id==1 ? str(Val(Symbol("Gallery text"))) : id==2 ? str(Val(Symbol("Scene text"))) : id==3 ? str(Val(:Notes)) : id==4 ? str(Val(Symbol("Clipboard text"))) : id==5 ? str(Val(Symbol("HTTP URL"))) : id==6 ? str(Val(Symbol("Text layout sample"))) : id==7 ? str(Val(Symbol("Code editor"))) : id==8 ? str(Val(Symbol("Completion input"))) : id==9 ? str(Val(Symbol("Zoom value"))) : id==10 ? str(Val(Symbol("Width value"))) : id==11 ? str(Val(Symbol("Depth value"))) : id==12 ? str(Val(Symbol("Length value"))) : id==13 ? str(Val(Symbol("Luminance value"))) : id==14 ? str(Val(Symbol("Width factor value"))) : id==16 ? str(Val(:Name)) : str(Val(Symbol("Color channel")))
    name=str(Val(Symbol("aria-label")));release(call_handle(el,Val(:setAttribute),name,label));release(name);release(label)
    callback=module_handle(Val(:textPlatformEvent))
    listen!(el,Val(:input),callback);listen!(el,Val(:select),callback);listen!(el,Val(:keyup),callback);listen!(el,Val(:keydown),callback)
    listen!(el,Val(:compositionstart),callback);listen!(el,Val(:compositionend),callback);listen!(el,Val(:blur),callback);release(callback)
    release(call_handle(stage,Val(:append),el));put!(EDITOR,keep(el));put!(FOCUSED,id);own!(STAGE,stage)
    p=model(id);render_editor!(p,el);release(call_handle(el,Val(:focus)));release(el);reset_caret!();place!(id,x,y,false);invalidate();true
end
end
