"""Julia input transitions for consumer widgets backed by the slot registry."""
module PortableWidgetInput
using ..BrowserWire
using ..PortableProperties
using ..PortableWidgetRegistry
const P=PortableProperties
const R=PortableWidgetRegistry
const PAGE_TAB=Int32(32)
@inline function arrayget(a::Int32,i::Int32)
    k=number(Float64(i));v=BrowserWire.foreign(Val(:_emval_get_property),Int32,a,k);release(k);v
end
"""Return a stable packed identity, or zero while a control needs its existing host."""
@inline function classify(hit::Int32,manager::Int32)::Int32
    index=num(hit,:bodyIndex);isfinite(index) && 0<=index<=2147483646.0 || return Int32(0)
    i=Base.unsafe_trunc(Int32,index);win=handle(hit,Val(:win));row=R.find(win,i)
    if row<0 || row>=Int32(0x01000000)
        release(win);return Int32(0)
    end
    window=call_handle(manager,Val(:get),win);release(win)
    body=handle(window,Val(:body));widgets=handle(body,Val(:widgets));spec=arrayget(widgets,i)
    disabled=num(hit,:disabled)
    allowed=(!isfinite(disabled) || disabled==0.0)
    checkbox=keyeq(spec,:kind,Val(:checkbox)) && R.slot(row,Int32(11))!=0
    button=(keyeq(spec,:kind,Val(:button)) || keyeq(spec,:kind,Val(:link))) && R.slot(row,Int32(12))!=0
    tab=keyeq(spec,:kind,Val(:tab)) && R.slot(row,Int32(18))!=0
    choice=keyeq(spec,:kind,Val(:choice)) && keyeq(hit,:kind,Val(:radio)) && R.slot(row,Int32(1))!=0
    option=num(hit,:bodyChoice)
    if choice
        choices=handle(spec,Val(:options));n=num(choices,:length);release(choices)
        choice=isfinite(option) && 0<=option<16 && n<=16 && row<Int32(0x00100000)
    end
    slider=keyeq(hit,:kind,Val(:slider)) && ((keyeq(spec,:kind,Val(:slider)) && R.slot(row,Int32(8))!=0) || (keyeq(spec,:kind,Val(:number)) && R.slot(row,Int32(4))!=0))
    release(spec);release(widgets);release(body);release(window)
    allowed && (checkbox || button || tab || slider || choice) || return Int32(0)
    if choice
        payload=(row<<4)|Base.unsafe_trunc(Int32,option)
        return ((payload>>16)<<24)|(Int32(19)<<16)|(payload & Int32(65535))
    end
    kind=slider ? Int32(18) : tab ? PAGE_TAB : Int32(17)
    return ((row>>16)<<24)|(kind<<16)|(row & Int32(65535))
end
@inline function hitheader()
    Ptr{Int32}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_widget_input),Int32))))
end
@inline function prepare!(n::Int32)::Bool
    h=hitheader();cap=unsafe_load(h,2)
    if n>cap
        n>Int32(30000000) && return false
        next=min(Int32(44_000_000),max(n,max(Int32(64),cap*Int32(2))));p=BrowserWire.foreign(Val(:wire_resize_slots),Int32,unsafe_load(h,1),next*Int32(48))
        p==0 && return false
        unsafe_store!(h,p,1);unsafe_store!(h,next,2)
    end
    return true
end
@inline rowid(data::Int32)=((data>>>24)<<16)|(data & Int32(65535))
@inline function geometry!(i::Int32,hit::Int32,data::Int32,manager::Int32)::Bool
    row=rowid(data);win=R.window(row);window=call_handle(manager,Val(:get),win);body=handle(window,Val(:body));widgets=handle(body,Val(:widgets));spec=arrayget(widgets,R.index(row))
    left=num(hit,:sourceX);width=num(hit,:sourceW);slider=keyeq(spec,:kind,Val(:slider))
    lo=slider ? 0.0 : num(spec,:min);hi=slider ? num(spec,:stops)-1.0 : num(spec,:max)
    p=Ptr{Float64}(UInt(reinterpret(UInt32,unsafe_load(hitheader(),1)))+UInt(reinterpret(UInt32,i))*UInt(48))
    unsafe_store!(p,left,1);unsafe_store!(p,width,2);unsafe_store!(p,lo,3);unsafe_store!(p,hi,4);unsafe_store!(p,slider ? 1.0 : 0.0,5)
    release(spec);release(widgets);release(body);release(window);release(win)
    return isfinite(left) && isfinite(width) && width>0 && isfinite(lo) && isfinite(hi) && hi>=lo
end
@inline function bounds(i::Int32)
    p=Ptr{Float64}(UInt(reinterpret(UInt32,unsafe_load(hitheader(),1)))+UInt(reinterpret(UInt32,i))*UInt(48))
    return (unsafe_load(p,1),unsafe_load(p,2),unsafe_load(p,3),unsafe_load(p,4),unsafe_load(p,5)!=0.0)
end
@inline function start_slider!(i::Int32)
    p=Ptr{Float64}(Ptr{UInt8}(hitheader())+8);a,b,c,d,e=bounds(i)
    unsafe_store!(p,a,1);unsafe_store!(p,b,2);unsafe_store!(p,c,3);unsafe_store!(p,d,4);unsafe_store!(p,e ? 1.0 : 0.0,5);nothing
end
@inline function dragbounds()
    p=Ptr{Float64}(Ptr{UInt8}(hitheader())+8)
    return (unsafe_load(p,1),unsafe_load(p,2),unsafe_load(p,3),unsafe_load(p,4),unsafe_load(p,5)!=0.0)
end
@inline function current(data::Int32)::Float64
    row=rowid(data);slot=R.slot(row,Int32(8));slot==0 && (slot=R.slot(row,Int32(4)))
    return P.number_at(slot)
end
@inline function asstring(value::Int32)::Int32
    ctor=global_handle(Val(:String));out=BrowserWire.invoke(ctor,value);release(ctor);out
end
@inline function slotvalue(row::Int32,field::Int32)::Int32
    return @inline P.readProperty(R.slot(row,field))
end
@inline function display(row::Int32,spec::Int32)::Int32
    if keyeq(spec,:kind,Val(:checkbox));v=slotvalue(row,Int32(11))
    elseif keyeq(spec,:kind,Val(:button)) || keyeq(spec,:kind,Val(:link));v=slotvalue(row,Int32(12))
    elseif keyeq(spec,:kind,Val(:number));v=slotvalue(row,Int32(4))
    elseif keyeq(spec,:kind,Val(:slider))
        i=Base.unsafe_trunc(Int32,P.number_at(R.slot(row,Int32(8))))
        strings=handle(spec,Val(:strings));numbers=handle(spec,Val(:numbers))
        if strings>8;v=arrayget(strings,i)
        elseif numbers>8;v=arrayget(numbers,i)
        else;v=number(num(spec,:first)+Float64(i)*num(spec,:step));end
        release(numbers);release(strings)
    else;v=slotvalue(row,Int32(1));end
    out=asstring(v);release(v);out
end
@inline function refresh(row::Int32,widgets::Int32,win::Int32)
    spec=arrayget(widgets,R.index(row));deps=handle(spec,Val(:dependents));n=Base.unsafe_trunc(Int32,num(deps,:length))
    for i in Int32(0):n-Int32(1)
        h=arrayget(deps,i);idx=Base.unsafe_trunc(Int32,valueof(h));release(h)
        target=R.find(win,idx);target<0 && continue
        out=arrayget(widgets,idx);textslot=R.slot(target,Int32(1))
        if textslot!=0 && keyeq(out,:kind,Val(:label))
            parts=handle(out,Val(:parts));count=Base.unsafe_trunc(Int32,num(parts,:length))
            ctor=global_handle(Val(:Array));items=BrowserWire.invoke(ctor);release(ctor)
            for j in Int32(0):count-Int32(1)
                part=arrayget(parts,j)
                if P.wire(Val(:_emval_is_number),part)
                    sourceidx=Base.unsafe_trunc(Int32,valueof(part));source=R.find(win,sourceidx)
                    if source>=0
                        sourceobj=arrayget(widgets,sourceidx);v=display(source,sourceobj);release(sourceobj)
                    else
                        v=str(Val(Symbol("")))
                    end
                else
                    v=keep(part)
                end
                release(call_handle(items,Val(:push),v));release(v);release(part)
            end
            sep=str(Val(Symbol("")));joined=call_handle(items,Val(:join),sep)
            @inline P.writeProperty(textslot,joined)
            release(joined);release(sep);release(items);release(parts)
        elseif textslot!=0 && (keyeq(out,:kind,Val(:reveal)) || keyeq(out,:kind,Val(:code)))
            toggle=num(out,:toggle);targetrow=isfinite(toggle) && toggle>=0 ? R.find(win,Base.unsafe_trunc(Int32,toggle)) : Int32(-1)
            visible=targetrow<0 || P.bool_at(R.slot(targetrow,Int32(11)))
            if visible;v=handle(out,keyeq(out,:kind,Val(:reveal)) ? Val(:revealed) : Val(:source))
            else;v=str(Val(Symbol("")));end
            @inline P.writeProperty(textslot,v);release(v)
        end
        release(out)
    end
    release(deps);release(spec);nothing
end
@inline function slider(data::Int32,manager::Int32,value::Float64)::Int32
    row=rowid(data);indexslot=R.slot(row,Int32(8));slot=indexslot!=0 ? indexslot : R.slot(row,Int32(4));slot==0 && return Int32(0)
    value=round(value);P.set_number!(slot,value)
    if indexslot==0
        boxed=number(value);text=asstring(boxed);@inline P.writeProperty(R.slot(row,Int32(1)),text);release(text);release(boxed)
    end
    win=R.window(row);window=call_handle(manager,Val(:get),win);body=handle(window,Val(:body));widgets=handle(body,Val(:widgets))
    refresh(row,widgets,win);release(widgets);release(body);release(window);release(win);return Int32(1)
end
@inline function choose(data::Int32,manager::Int32,delta::Int32,edge::Int32=Int32(0))::Int32
    payload=((data>>>24)<<16)|(data & Int32(65535));row=payload>>4;option=payload & Int32(15)
    win=R.window(row);window=call_handle(manager,Val(:get),win);body=handle(window,Val(:body));widgets=handle(body,Val(:widgets));spec=arrayget(widgets,R.index(row));choices=handle(spec,Val(:options));n=Base.unsafe_trunc(Int32,num(choices,:length))
    n=max(n,Int32(1))
    if edge<0
        option=Int32(0)
    elseif edge>0
        option=n-Int32(1)
    else
        option+=delta
        if option<0;option=n-Int32(1);elseif option>=n;option=Int32(0);end
    end
    value=arrayget(choices,option);@inline P.writeProperty(R.slot(row,Int32(1)),value);release(value)
    refresh(row,widgets,win);release(choices);release(spec);release(widgets);release(body);release(window);release(win)
    payload=(row<<4)|option
    return ((payload>>16)<<24)|(Int32(19)<<16)|(payload & Int32(65535))
end
# A page tab shares its workspace's active property slot with the other tabs.
@inline function tab_selected(data::Int32)::Bool
    row=rowid(data); slot=R.slot(row,Int32(18))
    return slot!=0 && P.number_at(slot)==Float64(R.index(row))
end
@inline function tab_target(current::Int32,count::Int32,code::Int32)::Int32
    count>0 || return Int32(-1)
    code==36 && return Int32(0)
    code==35 && return count-Int32(1)
    (code==37 || code==38) && return current<=0 ? count-Int32(1) : current-Int32(1)
    (code==39 || code==40) && return current>=count-Int32(1) ? Int32(0) : current+Int32(1)
    return Int32(-1)
end
@inline function tab_key(data::Int32,manager::Int32,code::Int32)::Int32
    row=rowid(data);active=R.slot(row,Int32(18));active==0 && return Int32(0)
    win=R.window(row);window=call_handle(manager,Val(:get),win)
    body=handle(window,Val(:body));workspace=handle(body,Val(:workspace));pages=handle(workspace,Val(:pages))
    n=num(pages,:length)
    count=isfinite(n) && 0<n<=2147483646.0 ? Base.unsafe_trunc(Int32,n) : Int32(0)
    target=tab_target(R.index(row),count,code)
    next=target>=0 ? (@inline R.find(win,target)) : Int32(-1)
    release(pages);release(workspace);release(body);release(window);release(win)
    next<0 && return Int32(0)
    P.set_number!(active,Float64(target))
    return ((next>>16)<<24)|(PAGE_TAB<<16)|(next & Int32(65535))
end
@inline function action(data::Int32,manager::Int32)::Int32
    row=((data>>>24)<<16)|(data & Int32(65535))
    checked=R.slot(row,Int32(11));count=R.slot(row,Int32(12));active=R.slot(row,Int32(18))
    if checked!=0
        P.set_bool!(checked,!P.bool_at(checked))
    elseif count!=0
        P.set_number!(count,P.number_at(count)+1.0)
    elseif active!=0
        P.set_number!(active,Float64(R.index(row)))
        return Int32(1)
    else
        return Int32(0)
    end
    win=R.window(row);window=call_handle(manager,Val(:get),win);body=handle(window,Val(:body));widgets=handle(body,Val(:widgets))
    spec=arrayget(widgets,R.index(row));increment=num(spec,:increment)
    if keyeq(spec,:kind,Val(:link))
        url=handle(spec,Val(:url))
        win_global=global_handle(Val(:window));tgt=str(Val(:_blank));flags=str(Val(Symbol("noopener,noreferrer")))
        release(call_handle(win_global,Val(:open),url,tgt,flags))
        release(flags);release(tgt);release(win_global);release(url)
    end
    if isfinite(increment) && increment>=0
        target=R.find(win,Base.unsafe_trunc(Int32,increment))
        if target>=0
            targetobj=arrayget(widgets,R.index(target));nslot=R.slot(target,Int32(4));isl=R.slot(target,Int32(8))
            if nslot!=0
                value=min(num(targetobj,:max),P.number_at(nslot)+1.0);P.set_number!(nslot,value)
                boxed=number(value);text=asstring(boxed);@inline P.writeProperty(R.slot(target,Int32(1)),text);release(text);release(boxed)
            elseif isl!=0
                P.set_number!(isl,min(num(targetobj,:stops)-1.0,P.number_at(isl)+1.0))
            end
            refresh(target,widgets,win);release(targetobj)
        end
    end
    refresh(row,widgets,win)
    release(spec);release(widgets);release(body);release(window);release(win);return Int32(1)
end
end
