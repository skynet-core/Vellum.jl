"""Julia-owned shared Gallery/Scene selection and measured choice rows."""
module PortableGalleryChoices
using ..BrowserWire
using ..FractalClockKernel
using ..PortableProperties
using ..PortableSettingsTypography
const K=FractalClockKernel
const P=PortableProperties
const TY=PortableSettingsTypography
@inline memory()=Ptr{UInt8}(UInt(reinterpret(UInt32,workspace())))
@inline function selected(p::Ptr{UInt8},which::Int32)::Int32
    value=P.number_at(P.gallery_id(which,Int32(3)))
    isfinite(value) ? Base.unsafe_trunc(Int32,min(max(value,0.0),2.0)) : Int32(0)
end
@inline opened(p::Ptr{UInt8},which::Int32)=P.bool_at(P.gallery_id(which,Int32(12))) ? Int32(1) : Int32(0)
@inline function setfont_for!(measure::Int32,size::Float64,mono::Bool)
    n=number(size);digits=call_handle(n,Val(:toString));suffix=mono ? str(Val(Symbol("px VellumMono"))) : str(Val(Symbol("px VellumView")))
    font=call_handle(digits,Val(:concat),suffix);setprop(measure,Val(:font),font)
    release(font);release(suffix);release(digits);release(n);return nothing
end
@inline setfont!(measure::Int32,size::Float64)=setfont_for!(measure,size,TY.mono(TY.BODY))
@inline function measured(measure::Int32,label::Val)::Float64
    text=str(label);metrics=call_handle(measure,Val(:measureText),text);width=num(metrics,:width)
    release(metrics);release(text);return isfinite(width) && width>=0.0 ? width : 0.0
end
@inline function hit(p::Int32,key::Val,kind::Val,label::Val,value::Float64,x::Float64,y::Float64,w::Float64,h::Float64)::Int32
    k=str(key);t=str(kind);v=number(value);l=str(label);a=number(x);b=number(y);c=number(w);d=number(h)
    result=call_handle(p,Val(:hit),k,t,v,l,a,b,c,d)
    release(k);release(t);release(v);release(l);release(a);release(b);release(c);release(d);return result
end
@inline function checked!(h::Int32,flag::Bool)
    v=number(flag ? 1.0 : 0.0);setprop(h,Val(:checked),v);release(v);return nothing
end
@inline function measure_labels(p::Int32,state::Int32,z::Float64)
    scale=TY.mono(TY.BODY) ? num(state,:settingsMonospaceScale) : num(state,:settingsProportionalScale)
    isfinite(scale) && scale>0 || (scale=1.0)
    ctx=child(state,:measure);setfont!(ctx,TY.size(TY.BODY,13z)*num(state,:fontScale)*scale/100.0)
    a=measured(ctx,Val(:First));b=measured(ctx,Val(:Second));c=measured(ctx,Val(:Third));release(ctx)
    return (a,b,c)
end
"""Apply choice clicks to Wasm-owned selection, synchronizing the host projection."""
@inline function choice_action_at(g::Int32,hitobj::Int32,which::Int32,mem::Ptr{UInt8})::Int32
    (which==0 || which==1) || return Int32(0)
    selected_id=P.gallery_id(which,Int32(3));combo_id=P.gallery_id(which,Int32(12))
    if keyeq(hitobj,:key,Val(:combo))
        P.set_bool!(combo_id,!P.bool_at(combo_id))
    elseif keyeq(hitobj,:key,Val(:radio0)) || keyeq(hitobj,:key,Val(:select0)) || keyeq(hitobj,:key,Val(:option0))
        P.set_number!(selected_id,0.0);P.set_bool!(combo_id,false)
    elseif keyeq(hitobj,:key,Val(:radio1)) || keyeq(hitobj,:key,Val(:select1)) || keyeq(hitobj,:key,Val(:option1))
        P.set_number!(selected_id,1.0);P.set_bool!(combo_id,false)
    elseif keyeq(hitobj,:key,Val(:radio2)) || keyeq(hitobj,:key,Val(:select2)) || keyeq(hitobj,:key,Val(:option2))
        P.set_number!(selected_id,2.0);P.set_bool!(combo_id,false)
    else
        return Int32(0)
    end
    return Int32(1)
end
function choice_action(g::Int32,hitobj::Int32,which::Int32)::Int32
    return choice_action_at(g,hitobj,which,memory())
end
@inline function indexed(array::Int32,i::Int32)::Int32
    key=number(Float64(i));value=BrowserWire.foreign(Val(:_emval_get_property),Int32,array,key);release(key);return value
end
@inline function numberprop!(object::Int32,key::Val,value::Float64)
    boxed=number(value);setprop(object,key,boxed);release(boxed);return nothing
end
@inline function is_window(hit::Int32,which::Int32)::Bool
    return which==0 ? keyeq(hit,:win,Val(:gallery)) : keyeq(hit,:win,Val(:scene))
end
@inline function is_choice(hit::Int32,radio::Bool,i::Int32)::Bool
    if radio
        return i==0 ? keyeq(hit,:key,Val(:radio0)) : i==1 ? keyeq(hit,:key,Val(:radio1)) : keyeq(hit,:key,Val(:radio2))
    end
    return i==0 ? keyeq(hit,:key,Val(:select0)) : i==1 ? keyeq(hit,:key,Val(:select1)) : keyeq(hit,:key,Val(:select2))
end
const HIT_MAP=Int32(13501024)
const HIT_CACHE_VALID=Int32(13501120)
const HIT_CACHE_LENGTH=Int32(13501124)
const INPUT_FOCUS=Int32(13900020)
@inline mapoffset(which::Int32,slot::Int32)=HIT_MAP+(which*Int32(11)+slot)*Int32(4)
@inline function mapped(hits::Int32,mem::Ptr{UInt8},which::Int32,slot::Int32)::Int32
    index=K.i32(mem,mapoffset(which,slot));return index<0 ? Int32(0) : indexed(hits,index)
end
@inline function window_hidden(manager::Int32,which::Int32)::Bool
    key=which==0 ? str(Val(:gallery)) : str(Val(:scene));win=call_handle(manager,Val(:get),key);release(key)
    hidden=num(win,:open)==0.0 || num(win,:collapsed)==1.0 || num(win,:minimized)==1.0
    release(win);return hidden
end
@inline function is_optional(hit::Int32,slot::Int32)::Bool
    return slot==7 ? keyeq(hit,:key,Val(:option0)) : slot==8 ? keyeq(hit,:key,Val(:option1)) : slot==9 ? keyeq(hit,:key,Val(:option2)) : keyeq(hit,:key,Val(:combo))
end
@inline function valid_choice_cache(hits::Int32,manager::Int32,mem::Ptr{UInt8},count::Int32)::Bool
    status=K.i32(mem,HIT_CACHE_VALID)
    ((status & Int32(3))==3 && K.i32(mem,HIT_CACHE_LENGTH)==count) || return false
    for which in Int32(0):Int32(1)
        hiddenbit=Int32(4)<<which
        if (status & hiddenbit)!=0
            window_hidden(manager,which) || return false
        else
            for slot in Int32(0):Int32(5)
                index=K.i32(mem,mapoffset(which,slot))
                (index>=0 && index<count) || return false
                h=indexed(hits,index);valid=is_window(h,which) && is_choice(h,slot<3,slot<3 ? slot : slot-Int32(3));release(h)
                valid || return false
            end
            for slot in Int32(7):Int32(10)
                index=K.i32(mem,mapoffset(which,slot));required=slot==10 || opened(mem,which)!=0
                if required
                    (index>=0 && index<count) || return false
                    h=indexed(hits,index);valid=is_window(h,which) && is_optional(h,slot);release(h)
                    valid || return false
                elseif index>=0
                    return false
                end
            end
            if which==1
                index=K.i32(mem,mapoffset(which,Int32(6)))
                (index>=0 && index<count) || return false
                h=indexed(hits,index);valid=is_window(h,Int32(1)) && keyeq(h,:key,Val(:sceneview));release(h)
                valid || return false
            end
        end
    end
    return true
end
@inline function scan_choice_hits!(hits::Int32,manager::Int32,mem::Ptr{UInt8})
    count=Base.unsafe_trunc(Int32,num(hits,:length))
    valid_choice_cache(hits,manager,mem,count) && return nothing
    K.i32!(mem,HIT_CACHE_VALID,Int32(0));K.i32!(mem,HIT_CACHE_LENGTH,count)
    for i in Int32(0):Int32(21);K.i32!(mem,HIT_MAP+i*Int32(4),Int32(-1));end
    for j in Int32(0):count-Int32(1)
        h=indexed(hits,j)
        which=is_window(h,Int32(0)) ? Int32(0) : is_window(h,Int32(1)) ? Int32(1) : Int32(-1)
        if which>=0
            for i in Int32(0):Int32(2)
                if is_choice(h,true,i)
                    K.i32!(mem,mapoffset(which,i),j)
                elseif is_choice(h,false,i)
                    K.i32!(mem,mapoffset(which,i+Int32(3)),j)
                end
            end
            if which==1 && keyeq(h,:key,Val(:sceneview))
                K.i32!(mem,mapoffset(which,Int32(6)),j)
            elseif keyeq(h,:key,Val(:option0))
                K.i32!(mem,mapoffset(which,Int32(7)),j)
            elseif keyeq(h,:key,Val(:option1))
                K.i32!(mem,mapoffset(which,Int32(8)),j)
            elseif keyeq(h,:key,Val(:option2))
                K.i32!(mem,mapoffset(which,Int32(9)),j)
            elseif keyeq(h,:key,Val(:combo))
                K.i32!(mem,mapoffset(which,Int32(10)),j)
            end
        end
        release(h)
    end
    status=Int32(0)
    for which in Int32(0):Int32(1)
        complete=true
        for slot in Int32(0):Int32(5)
            complete=complete && K.i32(mem,mapoffset(which,slot))>=0
        end
        which==1 && (complete=complete && K.i32(mem,mapoffset(which,Int32(6)))>=0)
        complete=complete && K.i32(mem,mapoffset(which,Int32(10)))>=0
        if opened(mem,which)!=0
            for slot in Int32(7):Int32(9);complete=complete && K.i32(mem,mapoffset(which,slot))>=0;end
        end
        if complete
            status |= Int32(1)<<which
        elseif window_hidden(manager,which)
            status |= (Int32(1)<<which) | (Int32(4)<<which)
        end
    end
    K.i32!(mem,HIT_CACHE_VALID,status)
    return nothing
end
@inline function drag_role()::Int32
    v=P.number_at(Int32(241))
    return v==1.0 ? TY.SMALL : v==2.0 ? TY.BODY : v==3.0 ? TY.MONO : v==4.0 ? TY.HEADING : TY.BUTTON
end
@inline function cut_text(text::Int32,ctx::Int32,width::Float64,word::Bool)::Int32
    n=Base.unsafe_trunc(Int32,num(text,:length));endpos=n
    while endpos>0
        zero=number(0.0);last=number(Float64(endpos));part=call_handle(text,Val(:slice),zero,last);release(zero);release(last)
        metrics=call_handle(ctx,Val(:measureText),part);fits=num(metrics,:width)<=width;release(metrics)
        if fits
            if !word || endpos==n;return part;end
            release(part)
            while endpos>0
                i=number(Float64(endpos-Int32(1)));c=call_handle(text,Val(:charCodeAt),i);release(i);code=valueof(c);release(c)
                code==32.0 && break
                endpos-=Int32(1)
            end
            endpos==0 && return str(Val(Symbol("")))
            zero=number(0.0);last=number(Float64(endpos-Int32(1)));part=call_handle(text,Val(:slice),zero,last);release(zero);release(last)
            return part
        end
        release(part);endpos-=Int32(1)
    end
    return str(Val(Symbol("")))
end
# BODY choices may use a monospace family without becoming MONO-role text.
@inline function semantic_choice_text(op::Int32,hits::Int32)::Bool
    (keyeq(op,:text,Val(:First)) || keyeq(op,:text,Val(:Second)) || keyeq(op,:text,Val(:Third))) || return false
    x=num(op,:tx);y=num(op,:ty);n=Base.unsafe_trunc(Int32,num(hits,:length))
    for i in Int32(0):n-Int32(1)
        h=indexed(hits,i)
        choice=(is_window(h,Int32(0)) || is_window(h,Int32(1))) && (is_choice(h,true,Int32(0)) || is_choice(h,true,Int32(1)) || is_choice(h,true,Int32(2)) || is_choice(h,false,Int32(0)) || is_choice(h,false,Int32(1)) || is_choice(h,false,Int32(2)) || is_optional(h,Int32(7)) || is_optional(h,Int32(8)) || is_optional(h,Int32(9)) || is_optional(h,Int32(10)))
        hx=num(h,:sourceX);hy=num(h,:sourceY);hw=num(h,:sourceW);hh=num(h,:sourceH);release(h)
        choice && hx<=x<=hx+hw && hy<=y<=hy+hh && return true
    end
    return false
end
@inline function semantic_drag_text(op::Int32,hits::Int32)::Bool
    x=num(op,:tx);y=num(op,:ty);n=Base.unsafe_trunc(Int32,num(hits,:length))
    for i in Int32(0):n-Int32(1)
        h=indexed(hits,i)
        drag=(is_window(h,Int32(0)) || is_window(h,Int32(1))) && keyeq(h,:key,Val(:drag))
        hx=num(h,:sourceX);hy=num(h,:sourceY);hw=num(h,:sourceW);hh=num(h,:sourceH);release(h)
        drag && hx<=x<=hx+hw && hy<=y<=hy+hh && return true
    end
    return false
end
@inline function patch_text_ops!(ops::Int32,hits::Int32,state::Int32,code::Bool,sx::Float64,sy::Float64,sw::Float64,sh::Float64)
    count=Base.unsafe_trunc(Int32,num(ops,:length))
    for j in Int32(0):count-Int32(1)
        op=indexed(ops,j);ty=num(op,:ty)
        text=child(op,:text)
        has_text=text!=Int32(2) && text!=Int32(4) && num(text,:length)>0.0
        release(text)
        if code && has_text && num(op,:mono)==1.0 && num(op,:roundflag)==0.0 && num(op,:shadow)==0.0 && !semantic_choice_text(op,hits) && !semantic_drag_text(op,hits)
            tx=num(op,:tx)
            if !(sx<=tx<=sx+sw && sy<=ty<=sy+sh)
                px=num(op,:px);numberprop!(op,Val(:ty),TY.baseline(TY.MONO,ty,px));numberprop!(op,Val(:px),TY.size(TY.MONO,px))
                numberprop!(op,Val(:mono),TY.mono(TY.MONO) ? 1.0 : 0.0)
            end
        end
        release(op)
    end
    nothing
end
@inline function append_focus_rect!(ops::Int32,x::Float64,y::Float64,w::Float64,h::Float64)
    (w<=0.0 || h<=0.0) && return nothing
    ctor=global_handle(Val(:Object));op=BrowserWire.invoke(ctor);release(ctor)
    numberprop!(op,Val(:x),x);numberprop!(op,Val(:y),y);numberprop!(op,Val(:w),w);numberprop!(op,Val(:h),h)
    numberprop!(op,Val(:color),7845620.0);numberprop!(op,Val(:tx),0.0);numberprop!(op,Val(:ty),0.0);numberprop!(op,Val(:px),1.0)
    numberprop!(op,Val(:ink),7845620.0);numberprop!(op,Val(:limit),0.0);numberprop!(op,Val(:mono),0.0);numberprop!(op,Val(:shadow),0.0)
    numberprop!(op,Val(:roundflag),0.0);numberprop!(op,Val(:cx),0.0);numberprop!(op,Val(:cy),0.0);numberprop!(op,Val(:cw),0.0);numberprop!(op,Val(:ch),0.0);numberprop!(op,Val(:imageid),0.0)
    empty=str(Val(Symbol("")));setprop(op,Val(:text),empty);release(empty)
    result=call_handle(ops,Val(:push),op);release(result);release(op);return nothing
end
@inline function append_choice_focus!(hits::Int32,ops::Int32,manager::Int32,mem::Ptr{UInt8})
    focus=K.i32(mem,INPUT_FOCUS);family=(focus>>24)&Int32(255);kind=(focus>>16)&Int32(255);which=(focus>>8)&Int32(255);id=focus&Int32(255)
    (kind==1 && 0<=which<=1) || return nothing
    slot=family==1 && 1<=id<=3 ? id-Int32(1) : family==2 && 1<=id<=3 ? id+Int32(2) : family==3 && 1<=id<=3 ? id+Int32(6) : family==4 && id==7 ? Int32(10) : Int32(-1)
    slot<0 && return nothing
    scan_choice_hits!(hits,manager,mem)
    hitobj=mapped(hits,mem,which,slot);hitobj==0 && return nothing
    x=num(hitobj,:x);y=num(hitobj,:y);w=num(hitobj,:w);h=num(hitobj,:h);release(hitobj)
    (isfinite(x) && isfinite(y) && isfinite(w) && isfinite(h) && w>0 && h>0) || return nothing
    line=min(2.0,min(w/2.0,h/2.0))
    append_focus_rect!(ops,x,y,w,line);append_focus_rect!(ops,x,y+h-line,w,line)
    append_focus_rect!(ops,x,y+line,line,max(0.0,h-2line));append_focus_rect!(ops,x+w-line,y+line,line,max(0.0,h-2line))
    return nothing
end
"""Patch semantic choice operations and hits with one pass over each collection."""
@inline function patch_choices_at(model::Int32,state::Int32,manager::Int32,mem::Ptr{UInt8})::Int32
    hits=child(model,:hits);ops=child(model,:ops)
    code=TY.code_changed();sx=NaN;sy=NaN;sw=0.0;sh=0.0
    if code
        key=str(Val(:settings));win=call_handle(manager,Val(:get),key);release(key)
        sx=num(win,:x);sy=num(win,:y);sw=num(win,:w);sh=num(win,:h);release(win)
    end
    code && patch_text_ops!(ops,hits,state,code,sx,sy,sw,sh)
    P.bool_at(Int32(92)) && append_choice_focus!(hits,ops,manager,mem)
    release(hits);release(ops);return Int32(1)
end
function patch_choices(model::Int32,state::Int32,manager::Int32)::Int32
    return patch_choices_at(model,state,manager,memory())
end
end
