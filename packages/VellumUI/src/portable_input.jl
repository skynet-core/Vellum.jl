"""Raw browser input, with hit routing and capture owned by Julia/Wasm."""
module PortableInput
include("design.jl")
using ..BrowserWire
using ..FractalClockKernel
using ..PaintGeometryKernel
using ..PortableGalleryChoices
using ..PortableProperties
using ..PortableGalleryInput
using ..PortableGalleryDate
import ..PortableGalleryViewport as GalleryViewport
using ..PortablePickerInput
using ..PortablePickerPaint
using ..PortableWidgetInput
using ..PortableWidgetRegistry
using ..PortableTableInput
using ..PortableText
using ..PortableNavigation
using ..PortableSettings
using ..PortableSettingsHover
using ..PortableClockInput
using ..PortableHTTP
using ..PortableModal
using ..PortableWindowManager
using ..PortableGroups
using ..PortablePanels
import ..PortableOptions as Options
const WM=PortableWindowManager
const PP=PortablePanels
const CI=PortableClockInput
const HTTP=PortableHTTP
const Modal=PortableModal
const HTTP_BUTTON=Int32(36)
const S=PortableSettings
const N=PortableNavigation
const K=FractalClockKernel
const G=PaintGeometryKernel
const C=PortableGalleryChoices
const P=PortableProperties
const GI=PortableGalleryInput
const GD=PortableGalleryDate
const Picker=PortablePickerInput
const PickerPaint=PortablePickerPaint
const WI=PortableWidgetInput
const WR=PortableWidgetRegistry
const TI=PortableTableInput
const T=PortableText
const BASE=Int32(13_900_000)
const INVALIDATE=BASE; const COUNT=BASE+Int32(4); const CAPTURE=BASE+Int32(8)
const POINTER=BASE+Int32(12); const PRESSED=BASE+Int32(16); const FOCUS=BASE+Int32(20); const FOCUS_INDEX=BASE+Int32(32)
const RECORDS=Int32(13_608_192); const STRIDE=Int32(40); const LIMIT=Int32(3000)
const WINDOWS=Int32(13_600_000); const WINSTRIDE=Int32(40); const WINCOUNT=BASE+Int32(28); const WINDOW_ENABLED=BASE+Int32(36)
const SLIDER_X=BASE+Int32(48);const SLIDER_W=BASE+Int32(56);const SLIDER_SAVED=BASE+Int32(64)
const NAV_STATE=BASE+Int32(80);const NAV_MANAGER=BASE+Int32(84);const NAV_HOST=BASE+Int32(88)
const NAV_WIDTH=BASE+Int32(96);const NAV_HEIGHT=BASE+Int32(104)
const NAV_TOUCH=BASE+Int32(112);const NAV_MOVED=BASE+Int32(116);const NAV_Y=BASE+Int32(120);const NAV_START=BASE+Int32(128);const NAV_RENDER_PENDING=BASE+Int32(136);const WINDOW_CURSOR=BASE+Int32(140);const WINDOW_CURSOR_SAVED=BASE+Int32(144)
const HOVER_DATA=BASE+Int32(148);const HOVER_TIMER=BASE+Int32(152);const HOVER_STEP=BASE+Int32(156);const HOVER_TIP=BASE+Int32(160)
const PICKER_Y=BASE+Int32(168);const PICKER_H=BASE+Int32(176)
const PICKER_ROW=BASE+Int32(184)
const PICKER_EDIT_OWNER=BASE+Int32(188);const PICKER_EDIT_PART=BASE+Int32(192)
const LAST_HITS=BASE+Int32(196)
const SLIDER_RECORDS=Int32(13_728_192);const SLIDER_LIMIT=Int32(175)
@inline memory()=Ptr{UInt8}(UInt(reinterpret(UInt32,workspace())))
@inline picker_owner(p::Ptr{UInt8},owner::Int32)=owner==3 ? K.i32(p,PICKER_ROW)+Int32(2) : owner
@inline function picker_close!(p::Ptr{UInt8})::Bool
    closed=false
    for owner in Int32(0):Int32(2)
        if Picker.get(owner,Int32(0))!=0.0
            Picker.set!(owner,Int32(0),0.0);closed=true
        end
    end
    row=K.i32(p,PICKER_ROW)-Int32(1)
    if row>=0 && Picker.get(row+Int32(3),Int32(0))!=0.0
        Picker.set!(row+Int32(3),Int32(0),0.0);closed=true
    end
    return closed
end
@inline function arrayget(a::Int32,i::Int32)::Int32
    index=number(Float64(i));v=BrowserWire.foreign(Val(:_emval_get_property),Int32,a,index);release(index);return v
end
@inline function arraydelete(a::Int32,i::Int32)
    index=number(Float64(i));one=number(1.0);r=call_handle(a,Val(:splice),index,one)
    release(r);release(one);release(index);return nothing
end
@inline function picker_spec(manager::Int32,hit::Int32)
    index=num(hit,:bodyIndex)
    (!isfinite(index) || index<0 || index>2147483646.0) && return (Int32(0),Int32(-1))
    win=child(hit,:win);row=WR.find(win,Base.unsafe_trunc(Int32,index))
    if row<0 || row>=Int32(0x01000000)
        release(win);return (Int32(0),Int32(-1))
    end
    window=call_handle(manager,Val(:get),win)
    if window<=4
        release(window);release(win);return (Int32(0),Int32(-1))
    end
    body=child(window,:body);widgets=child(body,:widgets)
    spec=arrayget(widgets,Base.unsafe_trunc(Int32,index));release(widgets);release(body);release(window);release(win)
    if num(spec,:picker)!=1.0
        release(spec);return (Int32(0),Int32(-1))
    end
    return (spec,row)
end
@inline function picker_load!(owner::Int32,spec::Int32,win::Int32)
    if Picker.get(owner,Int32(12))==0.0
        Picker.set!(owner,Int32(1),num(spec,:pickerH));Picker.set!(owner,Int32(2),num(spec,:pickerS))
        Picker.set!(owner,Int32(3),num(spec,:pickerV));Picker.set!(owner,Int32(4),num(spec,:pickerA))
        Picker.set!(owner,Int32(5),num(spec,:pickerPolicy));Picker.set!(owner,Int32(6),num(spec,:pickerAdditive))
        Picker.set!(owner,Int32(12),1.0)
    end
    channels=child(spec,:channels)
    if num(channels,:length)==3.0
        rgb=Int32(0)
        for i in Int32(0):Int32(2)
            item=arrayget(channels,i);index=Base.unsafe_trunc(Int32,valueof(item));release(item)
            row=WR.find(win,index);v=row<0 ? 0.0 : clamp(P.number_at(WR.slot(row,Int32(8))),0.0,255.0)
            rgb=(rgb<<8)|Base.unsafe_trunc(Int32,v)
        end
        rgb!=Picker.rgb(owner) && Picker.from_rgb!(owner,rgb,1.0,false)
    end
    release(channels);return nothing
end
@inline function picker_sync!(owner::Int32,manager::Int32)
    row=K.i32(memory(),PICKER_ROW)-Int32(1);row<0 && return nothing
    win=WR.window(row);window=call_handle(manager,Val(:get),win);body=child(window,:body);widgets=child(body,:widgets)
    spec=arrayget(widgets,WR.index(row))
    channels=child(spec,:channels)
    if num(channels,:length)==3.0
        rgb=Picker.rgb(owner)
        for i in Int32(0):Int32(2)
            item=arrayget(channels,i);index=Base.unsafe_trunc(Int32,valueof(item));release(item)
            channel=WR.find(win,index);value=Float64((rgb>>((Int32(2)-i)*Int32(8)))&Int32(255))
            if channel>=0
                data=((channel>>16)<<24)|(Int32(18)<<16)|(channel&Int32(65535))
                WI.slider(data,manager,value)
            end
        end
    end
    release(channels);release(spec);release(widgets);release(body);release(window);release(win);return nothing
end
@inline function picker_activate!(row::Int32,manager::Int32)
    p=memory();old=K.i32(p,PICKER_ROW)-Int32(1);owner=row+Int32(3)
    if old==row && Picker.get(owner,Int32(0))!=0.0
        Picker.set!(owner,Int32(0),0.0);return nothing
    end
    old>=0 && Picker.set!(old+Int32(3),Int32(0),0.0)
    win=WR.window(row);window=call_handle(manager,Val(:get),win);body=child(window,:body);widgets=child(body,:widgets)
    spec=arrayget(widgets,WR.index(row));picker_load!(owner,spec,win)
    K.i32!(p,PICKER_ROW,row+Int32(1));Picker.set!(owner,Int32(0),1.0)
    release(spec);release(widgets);release(body);release(window);release(win);return nothing
end
function pickerTextCommit(text::Int32)::Int32
    p=memory();owner=K.i32(p,PICKER_EDIT_OWNER);part=K.i32(p,PICKER_EDIT_PART)
    (10<=part<=13 && num(text,:length)>0) || return Int32(0)
    value=valueof(text);isfinite(value) || return Int32(0)
    Picker.numeric!(owner,part,value)
    if owner==2
        G.paint_set(p,Int32(3),Float64(Picker.rgb(owner)))
        G.paint_set(p,Int32(12),255.0*Picker.get(owner,Int32(4)))
    elseif owner>=3
        picker_sync!(owner,K.i32(p,NAV_MANAGER))
    end
    invalidate(p);return Int32(1)
end
@inline function retain!(p::Ptr{UInt8},slot::Int32,new::Int32)
    old=K.i32(p,slot);old!=0 && release(old)
    K.i32!(p,slot,keep(new));return nothing
end
@inline function choice(hit::Int32)::Bool
    return keyeq(hit,:key,Val(:radio0)) || keyeq(hit,:key,Val(:radio1)) || keyeq(hit,:key,Val(:radio2)) || keyeq(hit,:key,Val(:select0)) || keyeq(hit,:key,Val(:select1)) || keyeq(hit,:key,Val(:select2)) || keyeq(hit,:key,Val(:combo)) || keyeq(hit,:key,Val(:option0)) || keyeq(hit,:key,Val(:option1)) || keyeq(hit,:key,Val(:option2))
end
@inline function choicewin(hit::Int32)::Int32
    keyeq(hit,:win,Val(:gallery)) && return Int32(0)
    keyeq(hit,:win,Val(:scene)) && return Int32(1)
    return Int32(-1)
end
@inline function paintkind(hit::Int32)::Int32
    keyeq(hit,:key,Val(Symbol("app-paint-canvas"))) && return Int32(2)
    keyeq(hit,:key,Val(Symbol("app-paint-color-panel"))) && return Int32(30)
    (keyeq(hit,:key,Val(Symbol("app-paint-mode"))) || keyeq(hit,:key,Val(Symbol("app-paint-clear"))) || keyeq(hit,:key,Val(Symbol("app-paint-width"))) || keyeq(hit,:key,Val(Symbol("app-paint-color"))) || keyeq(hit,:key,Val(Symbol("app-paint-red"))) || keyeq(hit,:key,Val(Symbol("app-paint-green"))) || keyeq(hit,:key,Val(Symbol("app-paint-blue")))) && return Int32(3)
    return Int32(0)
end
@inline function paint_canvas_begin!(p::Ptr{UInt8},x::Float32,y::Float32,pan::Int32=Int32(0))
    G.paint_get(p,Int32(6))!=0 && (@inline G.paint_ui_pointer(p,Int32(0),x,y))
    @inline G.paint_pointer(p,Int32(0),x,y,pan)
    return nothing
end
@inline function paint_wheel_delta(delta::Float64,mode::Float64,height::Float64)::Float64
    return delta*(mode==1.0 ? 16.0 : mode==2.0 ? max(1.0,height) : 1.0)
end
@inline function galleryfield(hit::Int32)::Int32
    keyeq(hit,:key,Val(:check)) && return Int32(2)
    (keyeq(hit,:key,Val(:click)) || keyeq(hit,:key,Val(Symbol("click-image")))) && return Int32(7)
    keyeq(hit,:key,Val(:drag)) && return Int32(4)
    keyeq(hit,:key,Val(:toggle)) && return Int32(8)
    keyeq(hit,:key,Val(:visible)) && return Int32(9)
    keyeq(hit,:key,Val(:interactive)) && return Int32(10)
    keyeq(hit,:key,Val(:expanded)) && return Int32(13)
    keyeq(hit,:key,Val(:angle)) && return Int32(4)
    keyeq(hit,:key,Val(:low)) && return Int32(5)
    keyeq(hit,:key,Val(:high)) && return Int32(6)
    keyeq(hit,:key,Val(:colorOpen)) && return Int32(15)
    keyeq(hit,:key,Val(Symbol("color-0"))) && return Int32(20)
    keyeq(hit,:key,Val(Symbol("color-1"))) && return Int32(21)
    keyeq(hit,:key,Val(Symbol("color-2"))) && return Int32(22)
    keyeq(hit,:key,Val(Symbol("color-3"))) && return Int32(23)
    return Int32(0)
end
include("portable_scene_input.jl")
@inline function managed(hit::Int32,state::Int32)::Int32
    demo=num(state,:demo)
    (!isfinite(demo) || demo==0.0) && return Int32(0)
    keyeq(hit,:win,Val(:modals)) && (keyeq(hit,:key,Val(Symbol("modal-open-user"))) || keyeq(hit,:key,Val(Symbol("modal-open-save")))) && return Int32(37)
    keyeq(hit,:win,Val(:panels)) && keyeq(hit,:kind,Val(:checkbox)) && return Int32(27)
    keyeq(hit,:kind,Val(:output)) && return PASSIVE_OUTPUT
    if keyeq(hit,:kind,Val(:openurl)) && !isfinite(num(hit,:bodyIndex)) && (@inline desktop_link_id(hit))!=0
        return num(hit,:disabled)==1 ? Int32(7) : DESKTOP_LINK
    end
    if keyeq(hit,:win,Val(:scene))
        keyeq(hit,:kind,Val(:sceneview)) && return SCENE_VIEW
        (keyeq(hit,:key,Val(:scrollZoom)) || keyeq(hit,:key,Val(Symbol("reset-view")))) && return SCENE_COMMAND
    end
    which=choicewin(hit)
    if which>=0
        which==0 && keyeq(hit,:key,Val(:gallery_thumb)) && return GalleryViewport.THUMB
        disabled=num(hit,:disabled)
        if which==0 && GD.classify(hit)!=0
            return isfinite(disabled) && disabled!=0.0 ? Int32(7) : Int32(13)
        end
        if choice(hit)
            return isfinite(disabled) && disabled!=0.0 ? Int32(7) : Int32(1)
        end
        if galleryfield(hit)!=0
            isfinite(disabled) && disabled!=0.0 && return Int32(7)
            return keyeq(hit,:kind,Val(:slider)) ? Int32(9) : Int32(8)
        end
    end
    text=T.managed(hit,state)
    if text!=0
        disabled=num(hit,:disabled)
        return isfinite(disabled) && disabled!=0 ? Int32(7) : Int32(11)
    end
    keyeq(hit,:key,Val(Symbol("sync-theme"))) && return Int32(10)
    return keyeq(state,:app,Val(:paint3d)) ? paintkind(hit) : Int32(0)
end
@inline function contains(hit::Int32,x::Float64,y::Float64)::Bool
    a=num(hit,:x);b=num(hit,:y);w=num(hit,:w);h=num(hit,:h)
    return x>=a && y>=b && x<a+w && y<b+h
end
@inline function top_hit(p::Ptr{UInt8},x::Float64,y::Float64)::Int32
    i=K.i32(p,COUNT)-Int32(1)
    while i>=0
        o=RECORDS+i*STRIDE
        a=K.f64(p,o);b=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
        x>=a && y>=b && x<a+w && y<b+h && ((K.i32(p,o+Int32(32))>>16)&Int32(255))!=PASSIVE_OUTPUT && return i
        i-=Int32(1)
    end
    return Int32(-1)
end
@inline function allowed_window(p::Ptr{UInt8},index::Int32,x::Float64,y::Float64)::Bool
    which=K.i32(p,RECORDS+index*STRIDE+Int32(36));which<0 && return true
    i=K.i32(p,WINCOUNT)-Int32(1)
    while i>=0
        o=WINDOWS+i*WINSTRIDE
        a=K.f64(p,o);b=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
        if x>=a && y>=b && x<a+w && y<b+h
            K.i32(p,o+Int32(32))==which || return false
            if K.i32(p,WINDOW_ENABLED)!=0 && !modal_open(p) && !nav_compact(p,y)
                q=WM.wmstate();wi=WM.portable_window_hit(q,x,y)
                wi>0 && WM.portable_window_part(q,wi,x,y)!=Int32(0) && return false
            end
            return true
        end
        i-=Int32(1)
    end
    return false
end
"""Read a visible retained control's clipped bounds without changing focus or scheduling paint."""
function inputBounds(window::Int32,kind::Int32,id::Int32)::Int32
    p=memory()
    for i in Int32(0):K.i32(p,COUNT)-Int32(1)
        o=RECORDS+i*STRIDE;packed=K.i32(p,o+Int32(32))
        K.i32(p,o+Int32(36))==window && (packed&Int32(255))==id && ((packed>>16)&Int32(255))==kind || continue
        x=K.f64(p,o);y=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
        w>0 && h>0 && allowed_window(p,i,x+w/2,y+h/2) && top_hit(p,x+w/2,y+h/2)==i || continue
        box=WM.object()
        WM.setnum(box,Val(:x),x);WM.setnum(box,Val(:y),y);WM.setnum(box,Val(:w),w);WM.setnum(box,Val(:h),h)
        return box
    end
    return Int32(4)
end
@inline function clone_hit(hit::Int32,x::Float64,y::Float64,w::Float64,h::Float64)::Int32
    obj=global_handle(Val(:Object))
    item=call_handle(obj,Val(:assign),WM.object(),hit);release(obj)
    WM.setnum(item,Val(:x),x);WM.setnum(item,Val(:y),y)
    WM.setnum(item,Val(:w),w);WM.setnum(item,Val(:h),h)
    return item
end
@inline function window_top_hit(p::Ptr{UInt8},which::Int32,x::Float64,y::Float64)::Int32
    i=K.i32(p,COUNT)-Int32(1)
    while i>=0
        o=RECORDS+i*STRIDE
        if K.i32(p,o+Int32(36))==which
            a=K.f64(p,o);b=K.f64(p,o+Int32(8));wd=K.f64(p,o+Int32(16));ht=K.f64(p,o+Int32(24))
            x>=a && y>=b && x<a+wd && y<b+ht && ((K.i32(p,o+Int32(32))>>16)&Int32(255))!=PASSIVE_OUTPUT && return i
        end
        i-=Int32(1)
    end
    return Int32(-1)
end
"""List visible retained hits for `win` (or all windows when null) with clipped bounds."""
function inputHits(win::Int32)::Int32
    p=memory();array=global_handle(Val(:Array));out=BrowserWire.invoke(array);release(array)
    hits=K.i32(p,LAST_HITS);hits<=4 && return out
    for i in Int32(0):K.i32(p,COUNT)-Int32(1)
        o=RECORDS+i*STRIDE;packed=K.i32(p,o+Int32(32));kind=(packed>>16)&Int32(255);wid=K.i32(p,o+Int32(36))
        x=K.f64(p,o);y=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
        (w>0 && h>0) || continue
        hit=arrayget(hits,i)
        if win>4
            hwin=child(hit,:win)
            same=(BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,hwin,win)&1)!=0
            release(hwin)
            if !same || (kind!=PASSIVE_OUTPUT && kind!=SCENE_VIEW && (wid>=0 ? window_top_hit(p,wid,x+w/2,y+h/2) : top_hit(p,x+w/2,y+h/2))!=i)
                release(hit);continue
            end
        elseif !(allowed_window(p,i,x+w/2,y+h/2) && (kind==PASSIVE_OUTPUT || kind==SCENE_VIEW || top_hit(p,x+w/2,y+h/2)==i))
            release(hit);continue
        end
        item=clone_hit(hit,x,y,w,h);release(hit)
        release(call_handle(out,Val(:push),item));release(item)
    end
    return out
end
"""Return the currently focused Wasm control hit with clipped bounds, or null when unfocused."""
function inputFocus()::Int32
    p=memory();focus=K.i32(p,FOCUS);hits=K.i32(p,LAST_HITS)
    (focus!=0 && hits>4 && focus_valid(p,focus)) || return Int32(4)
    idx=K.i32(p,FOCUS_INDEX)-Int32(1)
    o=RECORDS+idx*STRIDE
    x=K.f64(p,o);y=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
    (w>0 && h>0 && allowed_window(p,idx,x+w/2,y+h/2)) || return Int32(4)
    hit=arrayget(hits,idx);item=clone_hit(hit,x,y,w,h);release(hit)
    return item
end
"""Move Wasm focus to one retained consumer control by window key and widget index."""
function inputFocusWidget(win::Int32,bodyIndex::Float64)::Int32
    p=memory();hits=K.i32(p,LAST_HITS);stage=K.i32(p,STAGE)
    (hits<=4 || !isfinite(bodyIndex) || bodyIndex<0) && return Int32(0)
    target_idx=Base.unsafe_trunc(Int32,bodyIndex);n=K.i32(p,COUNT)
    for i in Int32(0):n-Int32(1)
        o=RECORDS+i*STRIDE;data=K.i32(p,o+Int32(32));kind=(data>>16)&Int32(255)
        (kind==0 || kind==PASSIVE_OUTPUT) && continue
        hit=arrayget(hits,i);hwin=child(hit,:win)
        same=(BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,hwin,win)&1)!=0
        idx=num(hit,:bodyIndex);disabled=num(hit,:disabled)
        release(hwin);release(hit)
        if same && isfinite(idx) && Base.unsafe_trunc(Int32,idx)==target_idx && (!isfinite(disabled) || disabled==0.0)
            stage!=0 && focus_canvas(stage)
            K.i32!(p,FOCUS,data);K.i32!(p,FOCUS_INDEX,i+Int32(1))
            invalidate(p);return Int32(1)
        end
    end
    return Int32(0)
end
@inline function invalidate(p::Ptr{UInt8})
    fn=K.i32(p,INVALIDATE);fn==0 && return nothing
    r=BrowserWire.invoke(fn);release(r);return nothing
end
@inline halt(event::Int32)=(call_method(event,:preventDefault);call_method(event,:stopImmediatePropagation);nothing)
@inline function choose(p::Ptr{UInt8},id::Int32,which::Int32)
    selected=P.gallery_id(which,Int32(3));combo=P.gallery_id(which,Int32(12))
    if id==7
        P.set_bool!(combo,!P.bool_at(combo))
    else
        P.set_number!(selected,Float64((id-Int32(1))%Int32(3)));P.set_bool!(combo,false)
    end
    return nothing
end
@inline function choiceid(hit::Int32)::Int32
    (keyeq(hit,:key,Val(:radio0)) || keyeq(hit,:key,Val(:select0)) || keyeq(hit,:key,Val(:option0))) && return Int32(1)
    (keyeq(hit,:key,Val(:radio1)) || keyeq(hit,:key,Val(:select1)) || keyeq(hit,:key,Val(:option1))) && return Int32(2)
    (keyeq(hit,:key,Val(:radio2)) || keyeq(hit,:key,Val(:select2)) || keyeq(hit,:key,Val(:option2))) && return Int32(3)
    keyeq(hit,:key,Val(:combo)) && return Int32(7)
    return Int32(0)
end
@inline function choicefamily(hit::Int32)::Int32
    (keyeq(hit,:key,Val(:radio0)) || keyeq(hit,:key,Val(:radio1)) || keyeq(hit,:key,Val(:radio2))) && return Int32(1)
    (keyeq(hit,:key,Val(:select0)) || keyeq(hit,:key,Val(:select1)) || keyeq(hit,:key,Val(:select2))) && return Int32(2)
    (keyeq(hit,:key,Val(:option0)) || keyeq(hit,:key,Val(:option1)) || keyeq(hit,:key,Val(:option2))) && return Int32(3)
    return Int32(4)
end
@inline function paintid(hit::Int32)::Int32
    keyeq(hit,:key,Val(Symbol("app-paint-mode"))) && return Int32(1)
    keyeq(hit,:key,Val(Symbol("app-paint-clear"))) && return Int32(2)
    keyeq(hit,:key,Val(Symbol("app-paint-width"))) && return Int32(3)
    keyeq(hit,:key,Val(Symbol("app-paint-color"))) && return Int32(4)
    keyeq(hit,:key,Val(Symbol("app-paint-red"))) && return Int32(5)
    keyeq(hit,:key,Val(Symbol("app-paint-green"))) && return Int32(6)
    keyeq(hit,:key,Val(Symbol("app-paint-blue"))) && return Int32(7)
    return Int32(0)
end
@inline function point(event::Int32,stage::Int32)
    rect=call_handle(stage,Val(:getBoundingClientRect));x=num(event,:clientX)-num(rect,:left);y=num(event,:clientY)-num(rect,:top);release(rect)
    return (x,y)
end
@inline function focus_el(el::Int32)
    options=WM.object();WM.setnum(options,Val(:preventScroll),1.0)
    release(call_handle(el,Val(:focus),options));release(options);nothing
end
@inline function focus_canvas(stage::Int32)
    selector=str(Val(:canvas));canvas=call_handle(stage,Val(:querySelector),selector);release(selector)
    canvas>4 && focus_el(canvas);release(canvas);nothing
end
@inline function dom_control(stage::Int32,key::Int32,x::Float64,y::Float64,w::Float64,h::Float64)::Int32
    rect=call_handle(stage,Val(:getBoundingClientRect));sx=num(rect,:left);sy=num(rect,:top);release(rect)
    sel=str(Val(Symbol(".vd-hit:not([hidden]):not([disabled])")));list=call_handle(stage,Val(:querySelectorAll),sel);release(sel)
    len=Base.unsafe_trunc(Int32,num(list,:length));found=Int32(0);cx=sx+x+w*0.5;cy=sy+y+h*0.5
    for j in Int32(0):len-Int32(1)
        el=arrayget(list,j)
        if num(el,:tabIndex)>=0
            ds=handle(el,Val(:dataset));ek=handle(ds,Val(:key));release(ds)
            same=(BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,ek,key)&1)!=0;release(ek)
            if same
                r=call_handle(el,Val(:getBoundingClientRect));l=num(r,:left);t=num(r,:top);right=num(r,:right);bot=num(r,:bottom);release(r)
                if l<=cx<=right && t<=cy<=bot
                    found=el;break
                end
            end
        end
        release(el)
    end
    release(list);return found
end
@inline function dom_tabbable(hits::Int32,stage::Int32,i::Int32,x::Float64,y::Float64,w::Float64,h::Float64)::Int32
    hit=arrayget(hits,i);disabled=num(hit,:disabled)
    if (isfinite(disabled) && disabled!=0.0) || keyeq(hit,:kind,Val(:output))
        release(hit);return Int32(0)
    end
    tab=num(hit,:tab);sel=num(hit,:selected)
    if isfinite(tab) && tab!=0.0 && (!isfinite(sel) || sel==0.0)
        release(hit);return Int32(0)
    end
    chk=num(hit,:checked)
    if keyeq(hit,:kind,Val(:radio)) && (!isfinite(chk) || chk==0.0)
        release(hit);return Int32(0)
    end
    key=handle(hit,Val(:key));release(hit)
    el=dom_control(stage,key,x,y,w,h);release(key);return el
end
@inline function find_dom_index(p::Ptr{UInt8},stage::Int32,target::Int32)::Int32
    hits=K.i32(p,LAST_HITS);hits>4 && stage!=0 || return Int32(-1)
    rect=call_handle(stage,Val(:getBoundingClientRect));sx=num(rect,:left);sy=num(rect,:top);release(rect)
    r=call_handle(target,Val(:getBoundingClientRect))
    cx=num(r,:left)+num(r,:width)*0.5-sx;cy=num(r,:top)+num(r,:height)*0.5-sy;release(r)
    ds=handle(target,Val(:dataset));tkey=handle(ds,Val(:key));release(ds)
    tkey<=4 && (release(tkey);return Int32(-1))
    topwin=K.i32(p,WINDOW_ENABLED)!=0 ? WM.top_id(WM.wmstate()) : Int32(-1)
    n=K.i32(p,COUNT)
    for i in Int32(0):n-Int32(1)
        win=K.i32(p,RECORDS+i*STRIDE+Int32(36))
        if !(topwin>0 && win>=0 && win!=topwin)
            o=RECORDS+i*STRIDE;x=K.f64(p,o);y=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
            if x<=cx<x+w && y<=cy<y+h
                hit=arrayget(hits,i);hk=handle(hit,Val(:key))
                same=(BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,hk,tkey)&1)!=0
                release(hk);release(hit)
                if same
                    release(tkey);return i
                end
            end
        end
    end
    release(tkey);return Int32(-1)
end
@inline function radio_selected(hits::Int32,i::Int32)::Bool
    hits>4 || return true
    hit=arrayget(hits,i);chk=num(hit,:checked);release(hit)
    return isfinite(chk) && chk!=0.0
end
@inline function tab_focus(p::Ptr{UInt8},backward::Bool)::Bool
    n=K.i32(p,COUNT);i=K.i32(p,FOCUS_INDEX)-Int32(1)
    if i<0
        i=backward ? n : Int32(-1)
    end
    i+=backward ? Int32(-1) : Int32(1)
    topwin=K.i32(p,WINDOW_ENABLED)!=0 ? WM.top_id(WM.wmstate()) : Int32(-1)
    hits=K.i32(p,LAST_HITS);stage=K.i32(p,STAGE)
    while i>=0 && i<n
        o=RECORDS+i*STRIDE;data=K.i32(p,o+Int32(32));kind=(data>>16)&Int32(255);win=K.i32(p,o+Int32(36))
        if !(topwin>0 && win>=0 && win!=topwin)
            rx=K.f64(p,o);ry=K.f64(p,o+Int32(8));rw=K.f64(p,o+Int32(16));rh=K.f64(p,o+Int32(24))
            x=rx+rw*0.5;y=ry+rh*0.5
            if top_hit(p,x,y)==i && allowed_window(p,i,x,y)
                if (kind==GalleryViewport.THUMB || kind==37 || kind==34 || kind==33 || kind==27 || kind==DESKTOP_LINK || kind==SCENE_COMMAND || kind==1 || kind==3 || kind==8 || kind==9 || kind==10 || kind==11 || kind==13 || kind==14 || kind==15 || kind==16 || kind==17 || kind==18 || (kind==19 && radio_selected(hits,i)) || (kind==WI.PAGE_TAB && (@inline WI.tab_selected(data))) || kind==TI.KIND || kind==24 || kind==25 || kind==26 || kind==HTTP_BUTTON || (kind==12 && ((data>>24)&Int32(255))!=N.SCROLL))
                    stage!=0 && K.i32(p,FOCUS)==0 && focus_canvas(stage)
                    K.i32!(p,FOCUS,data);K.i32!(p,FOCUS_INDEX,i+Int32(1))
                    kind==3 && (@inline G.paint_ui_key(p,data & Int32(255),Int32(0)))
                    if kind==11
                        stage!=0 && T.start!(data & Int32(255),stage,x,y)
                    end
                    return true
                elseif kind==0 && stage!=0 && hits>4
                    el=dom_tabbable(hits,stage,i,rx,ry,rw,rh)
                    if el>4
                        focus_el(el);release(el)
                        K.i32!(p,FOCUS,Int32(0));K.i32!(p,FOCUS_INDEX,i+Int32(1))
                        return true
                    end
                end
            end
        end
        i+=backward ? Int32(-1) : Int32(1)
    end
    K.i32!(p,FOCUS,Int32(0));K.i32!(p,FOCUS_INDEX,Int32(0));return false
end
@inline function focus_valid(p::Ptr{UInt8},focus::Int32)::Bool
    n=K.i32(p,COUNT);i=Int32(0)
    while i<n
        o=RECORDS+i*STRIDE
        if K.i32(p,o+Int32(32))==focus
            x=K.f64(p,o)+K.f64(p,o+Int32(16))*0.5;y=K.f64(p,o+Int32(8))+K.f64(p,o+Int32(24))*0.5
            if (((focus>>16)&Int32(255))==16 || top_hit(p,x,y)==i) && allowed_window(p,i,x,y)
                K.i32!(p,FOCUS_INDEX,i+Int32(1));return true
            end
        end
        i+=Int32(1)
    end
    return false
end
"""Paint a canvas focus outline for raw controls after their geometry is known."""
@inline function append_input_focus(p::Ptr{UInt8},model::Int32)
    focus=K.i32(p,FOCUS);kind=(focus>>16)&Int32(255)
    (kind==GalleryViewport.THUMB || kind==37 || kind==34 || kind==33 || kind==27 || kind==DESKTOP_LINK || kind==SCENE_COMMAND || kind==3 || kind==8 || kind==9 || kind==10 || kind==12 || kind==13 || kind==14 || kind==15 || kind==16 || kind==17 || kind==18 || kind==19 || kind==WI.PAGE_TAB || kind==TI.KIND || kind==24 || kind==25 || kind==26 || kind==HTTP_BUTTON) || return nothing
    n=K.i32(p,COUNT);i=K.i32(p,FOCUS_INDEX)-Int32(1)
    if i<0 || i>=n || K.i32(p,RECORDS+i*STRIDE+Int32(32))!=focus
        i=Int32(0)
        while i<n && K.i32(p,RECORDS+i*STRIDE+Int32(32))!=focus
            i+=Int32(1)
        end
    end
    i>=n && return nothing
    o=RECORDS+i*STRIDE;x=K.f64(p,o);y=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
    (isfinite(x) && isfinite(y) && isfinite(w) && isfinite(h) && w>0 && h>0 && allowed_window(p,i,x+w/2,y+h/2)) || return nothing
    line=min(2.0,min(w/2.0,h/2.0));ops=child(model,:ops)
    C.append_focus_rect!(ops,x,y,w,line);C.append_focus_rect!(ops,x,y+h-line,w,line)
    C.append_focus_rect!(ops,x,y+line,line,max(0.0,h-2line));C.append_focus_rect!(ops,x+w-line,y+line,line,max(0.0,h-2line))
    release(ops);return nothing
end
@inline function raw_window(phase::Int32,x::Float64,y::Float64,id::Int32,modifier::Int32)::Int32
    fn=module_handle(Val(:wmPointerRaw));manager=module_handle(Val(:_vellumWindowManager))
    a=number(Float64(phase));b=number(x);c=number(y);d=number(Float64(id));mods=number(Float64(modifier))
    answer=BrowserWire.invoke(fn,manager,a,b,c,d,mods);value=valueof(answer)
    release(answer);release(mods);release(d);release(c);release(b);release(a);release(manager);release(fn)
    return isfinite(value) ? Base.unsafe_trunc(Int32,value) : Int32(0)
end
@inline function raw_chrome(code::Int32,shift::Int32)::Int32
    fn=module_handle(Val(:wmChromeKey));manager=module_handle(Val(:_vellumWindowManager));a=number(Float64(code));b=number(Float64(shift))
    answer=BrowserWire.invoke(fn,manager,a,b);value=valueof(answer)
    release(answer);release(b);release(a);release(manager);release(fn)
    return isfinite(value) ? Base.unsafe_trunc(Int32,value) : Int32(0)
end
@inline function chrome_paint(model::Int32)
    fn=module_handle(Val(:wmChromePaint));answer=BrowserWire.invoke(fn,model);release(answer);release(fn);return nothing
end
@inline function nav_activate(p::Ptr{UInt8},data::Int32)::Int32
    family=(data>>24)&Int32(255);id=data&Int32(255)
    family==N.RENDERER && K.i32!(p,NAV_RENDER_PENDING,Int32(1))
    result=@inline N.activate(family,id,K.i32(p,NAV_STATE),K.i32(p,NAV_MANAGER),K.i32(p,NAV_HOST),K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT),K.i32(p,INVALIDATE))
    family==N.RENDERER && result==0 && K.i32!(p,NAV_RENDER_PENDING,Int32(0))
    if result==2
        K.i32!(p,FOCUS,Int32(0));K.i32!(p,FOCUS_INDEX,Int32(0))
    end
    return result
end
@inline function settings_activate(p::Ptr{UInt8},id::Int32)::Int32
    17<=id<=19 && K.i32!(p,NAV_RENDER_PENDING,Int32(1))
    result=@inline S.activate(id,K.i32(p,NAV_STATE),K.i32(p,NAV_MANAGER),K.i32(p,NAV_HOST),K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT),K.i32(p,INVALIDATE))
    17<=id<=19 && result==0 && K.i32!(p,NAV_RENDER_PENDING,Int32(0))
    return result
end
@inline function window_over(p::Ptr{UInt8},name::Val,x::Float64,y::Float64,body::Bool)::Bool
    manager=K.i32(p,NAV_MANAGER);key=str(name);win=call_handle(manager,Val(:get),key);release(key)
    if win<=4
        release(win);return false
    end
    ident=num(win,:interactionId);top=num(win,:y)+num(win,:titleHeight);release(win)
    (isfinite(ident) && isfinite(top) && (body ? y>=top : y<top) && !modal_open(p)) || return false
    i=K.i32(p,WINCOUNT)-Int32(1)
    while i>=0
        o=WINDOWS+i*WINSTRIDE;a=K.f64(p,o);b=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
        if x>=a && y>=b && x<a+w && y<b+h;return K.i32(p,o+Int32(32))==Base.unsafe_trunc(Int32,ident);end
        i-=Int32(1)
    end
    return false
end
@inline settings_over(p,x,y,body=true) = window_over(p,Val(:settings),x,y,body)
@inline function nav_compact(p::Ptr{UInt8},y::Float64)::Bool
    return K.f64(p,NAV_WIDTH)<840.0 && P.bool_at(P.root_nav_id(Int32(3))) &&
           PP.compactPickerContains(y,K.f64(p,NAV_HEIGHT)) != 0
end
@inline function nav_over_window(p::Ptr{UInt8},x::Float64,y::Float64)::Bool
    for i in Int32(0):K.i32(p,WINCOUNT)-Int32(1)
        o=WINDOWS+i*WINSTRIDE;a=K.f64(p,o);b=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
        x>=a && y>=b && x<a+w && y<b+h && return true
    end
    return false
end
@inline modal_open(p::Ptr{UInt8})::Bool = Modal.active()
@inline function nav_welcome(p::Ptr{UInt8})::Bool
    state=K.i32(p,NAV_STATE)
    return state>4 && K.f64(p,NAV_WIDTH)<840.0 && num(state,:demo)!=0 && num(state,:welcome)!=0
end
@inline function window_cursor!(p::Ptr{UInt8},stage::Int32,code::Int32)
    current=K.i32(p,WINDOW_CURSOR);current==code && return nothing
    name=str(Val(:canvas));canvas=call_handle(stage,Val(:querySelector),name);release(name)
    if canvas==Int32(2) || canvas==Int32(4);release(canvas);return nothing;end
    style=handle(canvas,Val(:style));release(canvas)
    if current==0 && code!=0
        prior=handle(style,Val(:cursor));retain!(p,WINDOW_CURSOR_SAVED,prior);release(prior)
    end
    if code==0
        prior=K.i32(p,WINDOW_CURSOR_SAVED)
        if prior!=0;setprop(style,Val(:cursor),prior);release(prior);K.i32!(p,WINDOW_CURSOR_SAVED,Int32(0));end
    else
        name=code==1 ? str(Val(Symbol("ew-resize"))) : code==2 ? str(Val(Symbol("ns-resize"))) : code==3 ? str(Val(Symbol("nwse-resize"))) : code==4 ? str(Val(Symbol("nesw-resize"))) : code==6 ? str(Val(:pointer)) : str(Val(:move))
        setprop(style,Val(:cursor),name);release(name)
    end
    K.i32!(p,WINDOW_CURSOR,code);release(style);return nothing
end
@inline function cancel_hover!(p::Ptr{UInt8})
 timer=K.i32(p,HOVER_TIMER)
 if timer!=0
  win=global_handle(Val(:window));n=number(Float64(timer));release(call_handle(win,Val(:clearTimeout),n));release(n);release(win)
 end
 K.i32!(p,HOVER_TIMER,Int32(0));K.i32!(p,HOVER_DATA,Int32(0));K.i32!(p,HOVER_STEP,Int32(0));K.i32!(p,HOVER_TIP,Int32(0));nothing
end
@inline function hover_reduced()::Bool
 win=global_handle(Val(:window));query=str(Val(Symbol("(prefers-reduced-motion: reduce)")));media=call_handle(win,Val(:matchMedia),query)
 value=num(media,:matches);release(media);release(query);release(win);isfinite(value) && value!=0.0
end
@inline function hover_schedule!(p::Ptr{UInt8},delay::Float64)
 win=global_handle(Val(:window));callback=module_handle(Val(:settingsHoverTimer));d=number(max(0.0,delay));result=call_handle(win,Val(:setTimeout),callback,d)
 v=valueof(result);isfinite(v) && v>0 && v<=typemax(Int32) && K.i32!(p,HOVER_TIMER,Base.unsafe_trunc(Int32,v))
 release(result);release(d);release(callback);release(win);nothing
end
function settingsHoverTimer()::Int32
 p=memory();K.i32!(p,HOVER_TIMER,Int32(0));K.i32(p,HOVER_DATA)==0 && return Int32(0)
 doc=global_handle(Val(:document));hidden=num(doc,:hidden);release(doc)
 if isfinite(hidden) && hidden!=0.0;cancel_hover!(p);return Int32(0);end
 step=K.i32(p,HOVER_STEP);duration=hover_reduced() ? 0.0 : max(0.0,P.number_at(Int32(243)))
 if step<4
  step=duration==0.0 ? Int32(4) : step+Int32(1);K.i32!(p,HOVER_STEP,step);invalidate(p)
  if step<4;hover_schedule!(p,duration/4.0)
  elseif P.bool_at(Int32(245));hover_schedule!(p,0.0);end
 elseif P.bool_at(Int32(245))
  K.i32!(p,HOVER_TIP,Int32(1));invalidate(p)
 end
 Int32(1)
end
@inline function hover_move!(p::Ptr{UInt8},x::Float64,y::Float64)
 index=top_hit(p,x,y);data=Int32(0)
 if index>=0 && allowed_window(p,index,x,y) && settings_over(p,x,y)
  candidate=K.i32(p,RECORDS+index*STRIDE+Int32(32));kind=(candidate>>16)&Int32(255)
  (kind==14 || kind==15) && (data=candidate)
 end
 data==K.i32(p,HOVER_DATA) && return nothing
 had=K.i32(p,HOVER_DATA)!=0;cancel_hover!(p)
 if data!=0
  K.i32!(p,HOVER_DATA,data);duration=hover_reduced() ? 0.0 : max(0.0,P.number_at(Int32(243)))
  hover_schedule!(p,max(0.0,P.number_at(Int32(244)))+duration/4.0)
 end
 (had || data!=0) && invalidate(p);nothing
end
@inline function append_hover!(p::Ptr{UInt8},model::Int32,hits::Int32)
 data=K.i32(p,HOVER_DATA);data==0 && return nothing
 n=K.i32(p,COUNT);i=Int32(0)
 while i<n && K.i32(p,RECORDS+i*STRIDE+Int32(32))!=data;i+=Int32(1);end
 i>=n && return nothing
 o=RECORDS+i*STRIDE;x=K.f64(p,o);y=K.f64(p,o+Int32(8));w=K.f64(p,o+Int32(16));h=K.f64(p,o+Int32(24))
 step=K.i32(p,HOVER_STEP);t=PortableSettingsHover.easing(Float64(step)/4.0,P.number_at(Int32(246)))
 line=2.0*t;ops=child(model,:ops)
 if line>0.0
  C.append_focus_rect!(ops,x,y,w,line);C.append_focus_rect!(ops,x,y+h-line,w,line)
  C.append_focus_rect!(ops,x,y+line,line,max(0.0,h-2line));C.append_focus_rect!(ops,x+w-line,y+line,line,max(0.0,h-2line))
 end
 if K.i32(p,HOVER_TIP)!=0
  hit=arrayget(hits,i);label=handle(hit,Val(:label));release(hit)
  id=data & Int32(255)
  suffix=id==234 || id==235 ? str(Val(Symbol(" — highlight duration"))) : id==236 || id==237 ? str(Val(Symbol(" — delay before hover highlight"))) : id==238 ? str(Val(Symbol(" — show or hide help"))) : id==239 ? str(Val(Symbol(" — highlight motion curve"))) : 1<=id<=5 || 216<=id<=218 || id==228 ? str(Val(Symbol(" — expand or collapse"))) : 8<=id<=10 ? str(Val(Symbol(" — select color theme"))) : id==11 ? str(Val(Symbol(" — scale gallery text"))) : 12<=id<=14 ? str(Val(Symbol(" — align welcome text"))) : id==15 ? str(Val(Symbol(" — use wheel to zoom scene"))) : id==16 ? str(Val(Symbol(" — reset scene pan and zoom"))) : 17<=id<=19 ? str(Val(Symbol(" — choose renderer"))) : str(Val(Symbol(" — click to adjust")))
  text=call_handle(label,Val(:concat),suffix);release(label);release(suffix)
  tx=clamp(x,0.0,max(0.0,K.f64(p,NAV_WIDTH)-260.0));ty=min(y+h+4.0,K.f64(p,NAV_HEIGHT)-25.0)
  C.append_focus_rect!(ops,tx,ty,250.0,22.0)
  ctor=global_handle(Val(:Object));op=BrowserWire.invoke(ctor);release(ctor)
  C.numberprop!(op,Val(:x),tx+5.0);C.numberprop!(op,Val(:y),ty);C.numberprop!(op,Val(:w),0.0);C.numberprop!(op,Val(:h),0.0)
  C.numberprop!(op,Val(:color),16777215.0);C.numberprop!(op,Val(:tx),tx+5.0);C.numberprop!(op,Val(:ty),ty+15.0);C.numberprop!(op,Val(:px),12.0)
  C.numberprop!(op,Val(:ink),16777215.0);C.numberprop!(op,Val(:limit),240.0);C.numberprop!(op,Val(:mono),0.0);C.numberprop!(op,Val(:shadow),0.0)
  C.numberprop!(op,Val(:roundflag),0.0);C.numberprop!(op,Val(:cx),0.0);C.numberprop!(op,Val(:cy),0.0);C.numberprop!(op,Val(:cw),0.0);C.numberprop!(op,Val(:ch),0.0);C.numberprop!(op,Val(:imageid),0.0)
  setprop(op,Val(:text),text);release(text);release(call_handle(ops,Val(:push),op));release(op)
 end
 release(ops);nothing
end
@inline function window_hover!(p::Ptr{UInt8},stage::Int32,event::Int32,x::Float64,y::Float64)
    if modal_open(p) || nav_compact(p,y)
        window_cursor!(p,stage,Int32(0));return nothing
    end
    index=top_hit(p,x,y)
    if index>=0 && ((K.i32(p,RECORDS+index*STRIDE+Int32(32))>>16)&Int32(255))==HTTP_BUTTON && allowed_window(p,index,x,y)
        window_cursor!(p,stage,Int32(6));return nothing
    end
    state=K.i32(p,NAV_STATE);manager=K.i32(p,NAV_MANAGER)
    panel=PP.part(state,manager,K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT),x,y)
    if panel!=0
        window_cursor!(p,stage,panel==3 ? Int32(2) : Int32(1));return nothing
    end
    if K.i32(p,WINDOW_ENABLED)==0
        window_cursor!(p,stage,Int32(0));return nothing
    end
    q=WM.wmstate();i=WM.portable_window_hit(q,x,y)
    if i==0
        window_cursor!(p,stage,Int32(0));return nothing
    end
    part=WM.portable_window_part(q,i,x,y);ctrl=num(event,:ctrlKey);flags=WM.pw_flags(q,WM.pw_base(i))
    code=isfinite(ctrl) && ctrl!=0.0 && (flags & Int32(32))!=0 ? Int32(5) : WM.portable_window_cursor(part)
    window_cursor!(p,stage,code);return nothing
end
"""Route raw pointer and keyboard input against native linear-memory geometry."""
function inputEvent(event::Int32)::Int32
    p=memory();K.i32(p,INVALIDATE)==0 && return Int32(0)
    if keyeq(event,:type,Val(:lostpointercapture))
        raw=num(event,:pointerId);pid=isfinite(raw) ? Base.unsafe_trunc(Int32,raw) : Int32(-1)
        stage=child(event,:currentTarget);arg=number(Float64(pid));held=call_handle(stage,Val(:hasPointerCapture),arg)
        captured=valueof(held)!=0.0;release(held);release(arg);release(stage)
        if !captured && Modal.get(Int32(7))==pid+Int32(1)
            Modal.put(Int32(7),Int32(0));Modal.put(Int32(5),Int32(0))
        end
    end
    if keyeq(event,:type,Val(:click)) && Modal.get(Int32(8))!=0
        Modal.put(Int32(8),Int32(0));halt(event);return Int32(1)
    elseif keyeq(event,:type,Val(:pointerdown))
        Modal.put(Int32(8),Int32(0))
    end
    if Modal.active()
        if keyeq(event,:type,Val(:wheel)) || keyeq(event,:type,Val(:dblclick)) || keyeq(event,:type,Val(:click))
            halt(event);return Int32(1)
        elseif keyeq(event,:type,Val(:keydown))
            composing=num(event,:isComposing)
            isfinite(composing) && composing!=0.0 && T.get(T.FOCUSED)==16 && return Int32(0)
            raw=num(event,:keyCode);code=isfinite(raw) ? Base.unsafe_trunc(Int32,raw) : Int32(0)
            if code==27
                T.close!();Modal.dismiss!();T.focus_canvas!();halt(event);invalidate(p);return Int32(1)
            elseif code==9
                T.close!();T.focus_canvas!();shift=num(event,:shiftKey);back=isfinite(shift) && shift!=0
                current=Modal.get(Int32(2))
                next=if Modal.top()==1
                    back ? (current==1 ? Int32(3) : current==2 ? Int32(1) : current==4 ? Int32(2) : Int32(4)) :
                           (current==1 ? Int32(2) : current==2 ? Int32(4) : current==4 ? Int32(3) : Int32(1))
                else
                    current==4 ? Int32(5) : Int32(4)
                end
                Modal.put(Int32(1),Int32(0));Modal.put(Int32(2),next);halt(event);invalidate(p);return Int32(1)
            elseif Modal.top()==1 && Modal.get(Int32(2))==2 && (code==38 || code==40)
                Modal.put(Int32(4),code==38 ? Int32(0) : Int32(1));Modal.put(Int32(1),Int32(1));halt(event);invalidate(p);return Int32(1)
            elseif (code==13 || code==32) && T.get(T.FOCUSED)!=16
                id=Modal.get(Int32(2))
                if id==1
                    fx,fy,fw,fh=Modal.field_bounds(K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT));state=K.i32(p,NAV_STATE)
                    T.prepare_modal!(state,fx,fy,fw,fh) && T.start!(Int32(16),K.i32(p,STAGE),fx+fw/2,fy+fh/2)
                else
                    Modal.activate!(id)
                end
                halt(event);invalidate(p);return Int32(1)
            end
            target=child(event,:target);editor=T.get(T.EDITOR)
            editing=editor!=0 && BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,target,editor)!=0;release(target)
            editing || (halt(event);return Int32(1))
            return Int32(0)
        elseif keyeq(event,:type,Val(:keyup))
            target=child(event,:target);editor=T.get(T.EDITOR)
            editing=editor!=0 && BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,target,editor)!=0;release(target)
            editing || (halt(event);return Int32(1))
            return Int32(0)
        elseif keyeq(event,:type,Val(:pointerdown)) || keyeq(event,:type,Val(:pointerup)) || keyeq(event,:type,Val(:pointermove)) || keyeq(event,:type,Val(:pointercancel))
            stage=child(event,:currentTarget);x,y=point(event,stage);id=Modal.hit(x,y,K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT))
            pointer=num(event,:pointerId);pid=isfinite(pointer) ? Base.unsafe_trunc(Int32,pointer) : Int32(-1)
            if keyeq(event,:type,Val(:pointerdown))
                button=num(event,:button);primary=num(event,:isPrimary)
                if Modal.get(Int32(7))==0 && (!isfinite(button) || button==0.0) && (!isfinite(primary) || primary!=0.0)
                    Modal.put(Int32(7),pid+Int32(1));Modal.put(Int32(5),id)
                    if id==1 && Modal.top()==1
                        fx,fy,fw,fh=Modal.field_bounds(K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT))
                        if T.get(T.FOCUSED)!=16
                            T.prepare_modal!(K.i32(p,NAV_STATE),fx,fy,fw,fh) && T.start!(Int32(16),stage,x,y)
                        else
                            T.place!(Int32(16),x,y,false)
                        end
                        Modal.put(Int32(2),Int32(1))
                    end
                    pid>=0 && scene_capture!(stage,pid)
                end
            elseif keyeq(event,:type,Val(:pointermove)) && Modal.get(Int32(7))==pid+Int32(1) && Modal.get(Int32(5))==1 && T.get(T.FOCUSED)==16
                T.drag!(x,y)
            elseif keyeq(event,:type,Val(:pointercancel))
                if Modal.get(Int32(7))==pid+Int32(1);Modal.put(Int32(7),Int32(0));Modal.put(Int32(5),Int32(0));end
            elseif keyeq(event,:type,Val(:pointerup)) && Modal.get(Int32(7))==pid+Int32(1)
                Modal.put(Int32(8),Int32(1));Modal.put(Int32(7),Int32(0));pressed=Modal.get(Int32(5));Modal.put(Int32(5),Int32(0))
                if pressed==id
                    id!=1 && T.close!()
                    if id<0
                        Modal.dismiss!();T.focus_canvas!()
                    elseif id==1
                        Modal.put(Int32(2),Int32(1))
                    elseif id>0
                        Modal.put(Int32(2),(id==6 || id==7) ? Int32(2) : id);Modal.activate!(id);T.focus_canvas!()
                    end
                end
                invalidate(p)
            end
            halt(event);release(stage);return Int32(1)
        end
    elseif keyeq(event,:type,Val(:pointerdown)) || keyeq(event,:type,Val(:pointerup)) || keyeq(event,:type,Val(:pointercancel))
        stage=child(event,:currentTarget);x,y=point(event,stage);index=top_hit(p,x,y)
        data=index>=0 ? K.i32(p,RECORDS+index*STRIDE+Int32(32)) : Int32(0)
        id=((data>>16)&Int32(255))==37 && allowed_window(p,index,x,y) ? data&Int32(255) : Int32(0)
        pointer=num(event,:pointerId);pid=isfinite(pointer) ? Base.unsafe_trunc(Int32,pointer) : Int32(-1)
        button=num(event,:button);primary=num(event,:isPrimary)
        if keyeq(event,:type,Val(:pointerdown)) && id!=0 && Modal.get(Int32(7))==0 && (!isfinite(button) || button==0.0) && (!isfinite(primary) || primary!=0.0)
            Modal.put(Int32(5),id);Modal.put(Int32(7),pid+Int32(1));pid>=0 && scene_capture!(stage,pid)
            halt(event);release(stage);return Int32(1)
        elseif keyeq(event,:type,Val(:pointercancel)) && Modal.get(Int32(7))==pid+Int32(1)
            Modal.put(Int32(5),Int32(0));Modal.put(Int32(7),Int32(0));halt(event);release(stage);return Int32(1)
        elseif keyeq(event,:type,Val(:pointerup)) && Modal.get(Int32(7))==pid+Int32(1) && Modal.get(Int32(7))!=0
            Modal.put(Int32(8),Int32(1));pressed=Modal.get(Int32(5));Modal.put(Int32(5),Int32(0));Modal.put(Int32(7),Int32(0))
            if id!=0 && pressed==id
                T.close!();Modal.open!(id);K.i32!(p,FOCUS,(Int32(37)<<16)|id)
                if id==1
                    fx,fy,fw,fh=Modal.field_bounds(K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT))
                    T.prepare_modal!(K.i32(p,NAV_STATE),fx,fy,fw,fh) && T.start!(Int32(16),stage,fx+fw/2,fy+fh/2)
                else
                    T.focus_canvas!()
                end
                invalidate(p)
            end
            halt(event);release(stage);return Int32(1)
        end
        release(stage)
    end
    if keyeq(event,:type,Val(:dblclick))
        return scene_background_event!(p,event) ? Int32(1) : Int32(0)
    end
    if keyeq(event,:type,Val(:wheel))
        if K.i32(p,HOVER_DATA)!=0
            cancel_hover!(p)
            invalidate(p)
        end
        scene_background_event!(p,event) && return Int32(1)
        state=K.i32(p,NAV_STATE);stage=child(event,:currentTarget);x,y=point(event,stage);release(stage)
        index=top_hit(p,x,y)
        if index>=0 && allowed_window(p,index,x,y)
            data=K.i32(p,RECORDS+index*STRIDE+Int32(32))
            if keyeq(state,:app,Val(:paint3d)) && ((data>>16)&Int32(255))==2
                height=K.f64(p,RECORDS+index*STRIDE+Int32(24))
                delta=paint_wheel_delta(num(event,:deltaY),num(event,:deltaMode),height)
                changed=@inline G.paint_wheel(p,delta,Float32(x),Float32(y))
                halt(event);changed!=0 && invalidate(p);return Int32(1)
            end
            if ((data>>16)&Int32(255))==TI.KIND
                TI.wheel(data,num(event,:deltaY));halt(event);invalidate(p);return Int32(1)
            end
        end
        width=K.f64(p,NAV_WIDTH);base=num(state,:hostTextSize)/16.0;scale=max(1.0,min(1.35,width/1920.0))*base
        compact=nav_compact(p,y)
        sidebar=PP.readslot(PP.RIGHT_PX)>0 && x>=width-PP.readslot(PP.RIGHT_PX) && !nav_over_window(p,x,y)
        if !compact && K.i32(p,WINDOW_ENABLED)!=0 && settings_over(p,x,y,false)
            halt(event);return Int32(1)
        end
        if !compact && K.i32(p,WINDOW_ENABLED)!=0 && settings_over(p,x,y)
            changed=S.wheel!(num(event,:deltaY));halt(event);changed!=0 && invalidate(p);return Int32(1)
        end
        if !compact && K.i32(p,WINDOW_ENABLED)!=0 && GalleryViewport.limit()>0.0 && window_over(p,Val(:gallery),x,y,true)
            changed=GalleryViewport.scroll_to!(GalleryViewport.offset()+num(event,:deltaY))
            halt(event);changed && invalidate(p);return Int32(1)
        end
        if compact || sidebar
            delta=num(event,:deltaY);changed=N.wheel(delta,compact,scale)
            halt(event);changed!=0 && invalidate(p);return Int32(1)
        end
        return Int32(0)
    end
    if keyeq(event,:type,Val(:pointerleave))
        K.i32(p,HOVER_DATA)!=0 && (cancel_hover!(p);invalidate(p))
        if K.i32(p,CAPTURE)==0
            stage=child(event,:currentTarget);window_cursor!(p,stage,Int32(0));release(stage)
        end
        return Int32(0)
    end
    if keyeq(event,:type,Val(:focusout))
        target=child(event,:target);canvas=keyeq(target,:tagName,Val(:CANVAS));release(target)
        if canvas && T.get(T.FOCUSED)!=5 && T.get(T.FOCUSED)!=16 && K.i32(p,FOCUS)!=0 && K.i32(p,NAV_RENDER_PENDING)==0
            K.i32!(p,FOCUS,Int32(0));K.i32!(p,FOCUS_INDEX,Int32(0));invalidate(p)
        end
        return Int32(0)
    end
    if keyeq(event,:type,Val(:keydown))
        target=child(event,:target);canvas=keyeq(target,:tagName,Val(:CANVAS))
        if !canvas
            # The transient URL editor bubbles Tab to the stage. Keep the
            # canvas focus identity while moving to the adjacent Wasm control.
            raw=num(event,:keyCode)
            if T.get(T.FOCUSED)==5 && isfinite(raw) && raw==9
                release(target)
                shift=num(event,:shiftKey);back=isfinite(shift) && shift!=0
                T.close!();T.focus_canvas!()
                handled=tab_focus(p,back);invalidate(p)
                if handled
                    halt(event);return Int32(1)
                end
            elseif isfinite(raw) && raw==9
                stage=K.i32(p,STAGE)
                idx=stage!=0 ? find_dom_index(p,stage,target) : Int32(-1)
                release(target)
                if idx>=0
                    shift=num(event,:shiftKey);back=isfinite(shift) && shift!=0
                    K.i32!(p,FOCUS,Int32(0));K.i32!(p,FOCUS_INDEX,idx+Int32(1))
                    handled=tab_focus(p,back)
                    if !handled && K.i32(p,WINDOW_ENABLED)!=0
                        handled=raw_chrome(Int32(9),back ? Int32(1) : Int32(0))!=0
                        handled && stage!=0 && focus_canvas(stage)
                    end
                    invalidate(p)
                    if handled
                        halt(event);return Int32(1)
                    end
                end
            else
                release(target)
            end
            return Int32(0)
        end
        release(target)
        if Options.zoom_shortcut(event)
            halt(event);invalidate(p);return Int32(1)
        end
        raw=num(event,:keyCode);isfinite(raw) || return Int32(0)
        code=Base.unsafe_trunc(Int32,raw);focus=K.i32(p,FOCUS)
        if code==27
            closed=picker_close!(p)
            if closed
                halt(event);invalidate(p);return Int32(1)
            end
        end
        if focus!=0 && !focus_valid(p,focus)
            K.i32!(p,FOCUS,Int32(0));K.i32!(p,FOCUS_INDEX,Int32(0));focus=Int32(0);invalidate(p)
        end
        # Painting history belongs to the viewport and its toolbar, never to
        # text fields or unrelated canvas controls.
        kind=(focus>>16)&Int32(255)
        if (kind==2 || kind==3) && Picker.get(Int32(2),Int32(0))==0.0 && keyeq(K.i32(p,NAV_STATE),:app,Val(:paint3d))
            ctrl=num(event,:ctrlKey);meta=num(event,:metaKey);shift=num(event,:shiftKey);alt=num(event,:altKey)
            command=(isfinite(ctrl) && ctrl!=0) || (isfinite(meta) && meta!=0)
            shifted=isfinite(shift) && shift!=0
            if command && !(isfinite(alt) && alt!=0) && (code==90 || (code==89 && isfinite(ctrl) && ctrl!=0 && !shifted))
                changed=G.paint_history(p,code==89 || shifted ? Int32(1) : Int32(-1))
                halt(event);changed!=0 && invalidate(p);return Int32(1)
            end
        end
        if code==9
            shift=num(event,:shiftKey);back=isfinite(shift) && shift!=0
            if focus==0 && K.i32(p,WINDOW_ENABLED)!=0 && raw_chrome(code,back ? Int32(1) : Int32(0))!=0
                halt(event);invalidate(p);return Int32(1)
            end
            handled=tab_focus(p,back)
            if !handled && back && K.i32(p,WINDOW_ENABLED)!=0
                handled=raw_chrome(code,Int32(1))!=0
            end
            invalidate(p)
            if handled
                halt(event);return Int32(1)
            end
            return Int32(0)
        end
        if focus==0
            if K.i32(p,WINDOW_ENABLED)!=0 && raw_chrome(code,Int32(0))!=0
                halt(event);invalidate(p);return Int32(1)
            end
            return Int32(0)
        end
        id=focus & Int32(255);which=(focus>>8)&Int32(255);kind=(focus>>16)&Int32(255)
        kind==33 && (which=picker_owner(p,which))
        handled=false
        if kind==37 && (code==13 || code==32)
            T.close!();Modal.open!(id)
            if id==1
                fx,fy,fw,fh=Modal.field_bounds(K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT))
                T.prepare_modal!(K.i32(p,NAV_STATE),fx,fy,fw,fh) && T.start!(Int32(16),K.i32(p,STAGE),fx+fw/2,fy+fh/2)
            end
            handled=true
        elseif kind==27 && (code==13 || code==32)
            handled=PP.toggle!(K.i32(p,NAV_STATE),id)
        elseif kind==DESKTOP_LINK && code==13
            handled=open_link!(id)
        elseif kind==SCENE_COMMAND && (code==13 || code==32)
            handled=scene_command!(id)
        elseif kind==1
            if code==13 || code==32
                choose(p,id,which);handled=true
            elseif (code>=37 && code<=40) && id<=3
                next=(C.selected(p,which)+(code==37 || code==38 ? Int32(2) : Int32(1)))%Int32(3)+Int32(1)
                choose(p,next,which);K.i32!(p,FOCUS,(focus & Int32(-256))|next);handled=true
            end
        elseif kind==34 && (code==13 || code==32)
            picker_activate!(WI.rowid(focus),K.i32(p,NAV_MANAGER));handled=true
        elseif kind==33
            if 10<=id<=13 && (48<=code<=57 || 96<=code<=105 || code==190 || code==110 || code==8)
                editing=Picker.get(which,Int32(10))!=0.0
                value=editing ? Picker.get(which,Int32(8)) : 0.0
                factor=editing ? Picker.get(which,Int32(9)) : 0.0
                if code==190 || code==110
                    factor==0.0 && (factor=0.1)
                elseif code==8
                    value=0.0;factor=0.0
                else
                    digit=Float64(code>=96 ? code-96 : code-48)
                    if factor==0.0
                        value=value*10.0+digit
                    else
                        value+=digit*factor;factor*=0.1
                    end
                end
                Picker.set!(which,Int32(8),value);Picker.set!(which,Int32(9),factor);Picker.set!(which,Int32(10),1.0)
                Picker.numeric!(which,id,value)
                if which==2
                    G.paint_set(p,Int32(3),Float64(Picker.rgb(which)))
                    G.paint_set(p,Int32(12),255.0*Picker.get(which,Int32(4)))
                elseif which>=3
                    picker_sync!(which,K.i32(p,NAV_MANAGER))
                end
                handled=true
            elseif id<=3 && 37<=code<=40
                field=id==1 ? (code==38 || code==40 ? Int32(3) : Int32(2)) : id==2 ? Int32(1) : Int32(4)
                delta=(code==37 || code==40 ? -1.0 : 1.0)/100.0
                Picker.set!(which,field,clamp(Picker.get(which,field)+delta,0.0,1.0))
                if which==2
                    G.paint_set(p,Int32(3),Float64(Picker.rgb(which)))
                    G.paint_set(p,Int32(12),255.0*Picker.get(which,Int32(4)))
                elseif which>=3
                    picker_sync!(which,K.i32(p,NAV_MANAGER))
                end
                handled=true
            elseif id==9 && (code==13 || code==32)
                Picker.copy!(which);handled=true
            elseif (4<=id<=7 || id==14) && (code==13 || code==32)
                Picker.pointer!(which,id,0.0,0.0,0.0,0.0,1.0,1.0)
                which==2 && G.paint_set(p,Int32(13),Picker.get(which,Int32(6)))
                which>=3 && picker_sync!(which,K.i32(p,NAV_MANAGER))
                handled=true
            end
        elseif kind==3
            handled=(@inline G.paint_ui_key(p,Int32(0),code))!=0
        elseif kind==8 && (code==13 || code==32)
            handled=id==15 ? (Picker.toggle!(which);true) : GI.button!(which,id)!=0
        elseif kind==9
            handled=GI.slider_key!(which,id,code)!=0
        elseif kind==10 && (code==13 || code==32)
            handled=GI.sync_theme!()!=0
        elseif kind==HTTP_BUTTON && (code==13 || code==32)
            repeat=num(event,:repeat)
            handled=(isfinite(repeat) && repeat!=0) || (@inline HTTP.activate(K.i32(p,NAV_STATE),K.i32(p,NAV_HOST),K.i32(p,INVALIDATE),id))!=0
            stage=K.i32(p,STAGE);stage!=0 && window_cursor!(p,stage,Int32(0))
        elseif kind==24 && (code==13 || code==32)
            handled=CI.activate(K.i32(p,NAV_STATE),id)!=0
        elseif kind==25 || kind==26
            handled=CI.key(K.i32(p,NAV_STATE),id,code)!=0
        elseif kind==TI.KIND
            handled=TI.keyboard(focus,code)!=0
        elseif kind==19
            if code==13 || code==32
                WI.choose(focus,K.i32(p,NAV_MANAGER),Int32(0));handled=true
            elseif code==35 || code==36
                next=WI.choose(focus,K.i32(p,NAV_MANAGER),Int32(0),code==35 ? Int32(1) : Int32(-1))
                K.i32!(p,FOCUS,next);handled=true
            elseif 37<=code<=40
                next=WI.choose(focus,K.i32(p,NAV_MANAGER),code==37 || code==38 ? Int32(-1) : Int32(1))
                K.i32!(p,FOCUS,next);handled=true
            end
        elseif kind==18 && (code==35 || code==36 || 37<=code<=40)
            i=K.i32(p,FOCUS_INDEX)-Int32(1);left,width,lo,hi,isindex=WI.bounds(i)
            value=code==36 ? lo : code==35 ? hi : clamp(WI.current(focus)+(code==37 || code==40 ? -1.0 : 1.0),lo,hi)
            handled=WI.slider(focus,K.i32(p,NAV_MANAGER),value)!=0
        elseif kind==WI.PAGE_TAB
            if code==13 || code==32
                handled=WI.action(focus,K.i32(p,NAV_MANAGER))!=0
            elseif code==35 || code==36 || 37<=code<=40
                next=(@inline WI.tab_key(focus,K.i32(p,NAV_MANAGER),code))
                if next!=0
                    K.i32!(p,FOCUS,next);handled=true
                end
            end
        elseif kind==17 && (code==13 || code==32)
            handled=WI.action(focus,K.i32(p,NAV_MANAGER))!=0
        elseif kind==13
            if code==13 || code==32
                handled=GD.action(which,id)!=0
            elseif code==27
                handled=GD.action(which,Int32(8))!=0
            end
        elseif kind==14 && (code==13 || code==32)
            handled=settings_activate(p,id)!=0
        elseif kind==16 || (kind==14 && (code==33 || code==34 || code==35 || code==36))
            current=P.number_at(P.settings_id(Int32(17)));limit=P.number_at(P.settings_id(Int32(18)))
            if code==36 || code==35 || code==33 || code==34
                if code==33 || code==34
                    key=str(Val(:settings));win=call_handle(K.i32(p,NAV_MANAGER),Val(:get),key);release(key)
                    title=num(win,:titleHeight)
                    page=max(title,num(win,:h)-title-22.0);release(win)
                    value=current+(code==33 ? -page : page)
                else
                    value=code==36 ? 0.0 : limit
                end
                S.scroll_to!(clamp(value,0.0,max(0.0,limit)))
                K.i32!(p,FOCUS,(Int32(16)<<16)|Int32(20));handled=true
            end
        elseif kind==GalleryViewport.THUMB && code in (33,34,35,36,38,40)
            key=str(Val(:gallery));window=call_handle(K.i32(p,NAV_MANAGER),Val(:get),key);release(key)
            page=num(window,:h)-num(window,:titleHeight);release(window)
            current=GalleryViewport.offset()
            position=code==36 ? 0.0 : code==35 ? GalleryViewport.limit() :
                     code==33 ? current-page : code==34 ? current+page : current+(code==38 ? -16.0 : 16.0)
            GalleryViewport.scroll_to!(position);handled=true
        elseif kind==15
            handled=(id==11 ? S.slider_key!(code) : S.SS.channel_key!(id,code))!=0
        elseif kind==12
            family=(focus>>24)&Int32(255)
            if code==13 || code==32
                handled=nav_activate(p,focus)!=0
            elseif family==N.MODE && 37<=code<=40
                next=id==1 ? Int32(2) : Int32(1)
                data=(focus & Int32(-256))|next;handled=nav_activate(p,data)!=0
                K.i32!(p,FOCUS,data)
            end
        end
        if handled
            halt(event);invalidate(p);return Int32(1)
        end
        return Int32(0)
    end
    down=keyeq(event,:type,Val(:pointerdown));move=keyeq(event,:type,Val(:pointermove));up=keyeq(event,:type,Val(:pointerup))
    cancel=keyeq(event,:type,Val(:pointercancel)) || keyeq(event,:type,Val(:lostpointercapture))
    (down || move || up || cancel) || return Int32(0)
    idvalue=num(event,:pointerId);isfinite(idvalue) || return Int32(0)
    id=Base.unsafe_trunc(Int32,idvalue);capture=K.i32(p,CAPTURE)
    scene_contacts!(p,event,id,down,move,up,cancel) && return Int32(1)
    if !down && capture==0
        if move && !keyeq(event,:pointerType,Val(:touch))
            stage=child(event,:currentTarget);x,y=point(event,stage);window_hover!(p,stage,event,x,y);hover_move!(p,x,y);release(stage)
        end
        return Int32(0)
    elseif !down && K.i32(p,POINTER)!=id
        halt(event);return Int32(1)
    end
    stage=child(event,:currentTarget);x,y=point(event,stage)
    if down
        S.stop_scroll!()
        if capture!=0
            halt(event);release(stage);return Int32(1)
        end
        button=num(event,:button);primary=num(event,:isPrimary)
        if (isfinite(button) && button!=0) || (isfinite(primary) && primary==0)
            release(stage);return Int32(0)
        end
        ctrl=num(event,:ctrlKey);meta=num(event,:metaKey);alt=num(event,:altKey)
        if (isfinite(meta) && meta!=0) || (isfinite(alt) && alt!=0)
            release(stage);return Int32(0)
        end
        modifier=isfinite(ctrl) && ctrl!=0 ? Int32(2) : Int32(0)
        T.close!()
        pickerindex=top_hit(p,x,y)
        pickerhit=pickerindex>=0 && 33<=((K.i32(p,RECORDS+pickerindex*STRIDE+Int32(32))>>16)&Int32(255))<=34
        pickerdata=pickerindex>=0 ? K.i32(p,RECORDS+pickerindex*STRIDE+Int32(32)) : Int32(0)
        pickerkind=(pickerdata>>16)&Int32(255);pickerid=pickerdata&Int32(255)
        pickeranchor=(pickerkind==8 && pickerid==15) || (pickerkind==3 && pickerid==4)
        if !pickerhit && !pickeranchor
            picker_close!(p) && invalidate(p)
        end
        if !pickerhit && K.i32(p,WINDOW_ENABLED)!=0 && !nav_compact(p,y) && !modal_open(p) && raw_window(Int32(1),x,y,id,modifier)==1
            K.i32!(p,CAPTURE,Int32(4));K.i32!(p,POINTER,id)
            part=WM.pw_int(WM.pw_load(WM.wmstate(),7));code=WM.portable_window_cursor(part)
            window_cursor!(p,stage,part==1 ? Int32(5) : code)
            ident=number(Float64(id));r=call_handle(stage,Val(:setPointerCapture),ident);release(r);release(ident)
            halt(event);invalidate(p);release(stage);return Int32(1)
        end
        paintpan=modifier!=0 && pickerindex>=0 && allowed_window(p,pickerindex,x,y) && keyeq(K.i32(p,NAV_STATE),:app,Val(:paint3d)) && pickerkind==2
        if modifier!=0 && !paintpan
            release(stage);return Int32(0)
        end
        if modifier==0 && !modal_open(p) && !nav_compact(p,y)
            splitter=PP.part(K.i32(p,NAV_STATE),K.i32(p,NAV_MANAGER),K.f64(p,NAV_WIDTH),K.f64(p,NAV_HEIGHT),x,y)
            if splitter!=0
                PP.begin!(splitter,x,y);K.i32!(p,CAPTURE,Int32(28));K.i32!(p,POINTER,id)
                window_cursor!(p,stage,splitter==3 ? Int32(2) : Int32(1));scene_capture!(stage,id)
                halt(event);release(stage);return Int32(1)
            end
        end
        index=top_hit(p,x,y)
        if index<0 || !allowed_window(p,index,x,y)
            release(stage);return Int32(0)
        end
        data=K.i32(p,RECORDS+index*STRIDE+Int32(32));capture=(data>>16)&Int32(255)
        if capture==0 || capture==7
            release(stage);return Int32(0)
        end
        K.i32(p,WINDOW_ENABLED)!=0 && raw_chrome(Int32(27),Int32(0))
        K.i32!(p,CAPTURE,capture);K.i32!(p,POINTER,id);K.i32!(p,PRESSED,data)
        if capture!=30
            TI.puth!(Int32(3),Int32(0))
            K.i32!(p,FOCUS,data);K.i32!(p,FOCUS_INDEX,index+Int32(1))
        end
        if capture==SCENE_VIEW
            scene_point!(scene_memory(),POINT1,x,y)
        elseif capture==33
            rec=RECORDS+index*STRIDE
            K.f64!(p,SLIDER_X,K.f64(p,rec));K.f64!(p,PICKER_Y,K.f64(p,rec+Int32(8)))
            K.f64!(p,SLIDER_W,K.f64(p,rec+Int32(16)));K.f64!(p,PICKER_H,K.f64(p,rec+Int32(24)))
            part=data&Int32(255);owner=picker_owner(p,(data>>8)&Int32(255))
            if 10<=part<=13
                Picker.set!(owner,Int32(10),0.0)
                K.f64!(p,NAV_START,x);K.f64!(p,SLIDER_SAVED,Picker.numeric_value(owner,part));K.i32!(p,NAV_MOVED,Int32(0))
            end
            part<=3 && Picker.pointer!(owner,part,x,y,K.f64(p,SLIDER_X),K.f64(p,PICKER_Y),K.f64(p,SLIDER_W),K.f64(p,PICKER_H))
        elseif capture==GalleryViewport.THUMB
            K.f64!(p,NAV_Y,y);K.f64!(p,NAV_START,GalleryViewport.offset())
            key=str(Val(:gallery));win=call_handle(K.i32(p,NAV_MANAGER),Val(:get),key);release(key)
            title=num(win,:titleHeight);body=num(win,:h)-title-7.0*title/34.0;release(win)
            K.f64!(p,SLIDER_W,max(0.0,body-K.f64(p,RECORDS+index*STRIDE+Int32(24))))
        elseif capture==29
            K.f64!(p,NAV_Y,y);K.f64!(p,NAV_START,P.number_at(P.settings_id(Int32(17))))
            manager=K.i32(p,NAV_MANAGER);key=str(Val(:settings));win=call_handle(manager,Val(:get),key);release(key)
            width=K.f64(p,NAV_WIDTH);base=num(K.i32(p,NAV_STATE),:hostTextSize)/16.0
            z=width<840.0 ? 1.0 : max(1.0,min(1.35,width/1920.0))*base
            body=max(0.0,num(win,:h)-num(win,:titleHeight)-2z);release(win)
            K.f64!(p,SLIDER_W,max(0.0,body-K.f64(p,RECORDS+index*STRIDE+Int32(24))))
        elseif (capture==10 || capture==14 || capture==15 || capture==16) && keyeq(event,:pointerType,Val(:touch)) && settings_over(p,x,y)
            K.i32!(p,NAV_TOUCH,Int32(2));K.i32!(p,NAV_MOVED,Int32(0))
            K.f64!(p,NAV_Y,y);K.f64!(p,NAV_START,P.number_at(P.settings_id(Int32(17))))
            if capture==15
                source=(data>>24)&Int32(255);rec=SLIDER_RECORDS+(source-Int32(1))*Int32(16)
                K.f64!(p,SLIDER_X,K.f64(p,rec));K.f64!(p,SLIDER_W,K.f64(p,rec+Int32(8)))
                K.f64!(p,SLIDER_SAVED,(data&Int32(255))==11 ? P.number_at(P.settings_id(Int32(6))) : S.SS.saved_color())
            end
        elseif capture==DESKTOP_LINK
            istouch=keyeq(event,:pointerType,Val(:touch)) && nav_welcome(p)
            K.i32!(p,NAV_TOUCH,istouch ? Int32(1) : Int32(0));K.i32!(p,NAV_MOVED,Int32(0))
            if istouch
                start=num(K.i32(p,NAV_STATE),:welcomeScroll)
                K.f64!(p,NAV_Y,y);K.f64!(p,NAV_START,isfinite(start) ? start : 0.0)
            end
        elseif capture==12
            family=(data>>24)&Int32(255)
            istouch=keyeq(event,:pointerType,Val(:touch))
            scrolling=istouch && nav_compact(p,y) && (family==N.WINDOW || family==N.SCROLL)
            K.i32!(p,NAV_TOUCH,scrolling ? Int32(1) : Int32(0));K.i32!(p,NAV_MOVED,Int32(0))
            K.f64!(p,NAV_Y,y);K.f64!(p,NAV_START,P.number_at(P.root_nav_id(Int32(9))))
        elseif capture==11
            T.start!(data & Int32(255),stage,x,y)
        elseif capture==26
            CI.drag(K.i32(p,NAV_STATE),Int32(0),x)
        elseif capture==25
            source=(data>>24)&Int32(255);rec=SLIDER_RECORDS+(source-Int32(1))*Int32(16)
            K.f64!(p,SLIDER_X,K.f64(p,rec));K.f64!(p,SLIDER_W,K.f64(p,rec+Int32(8)))
            field=data&Int32(255);K.f64!(p,SLIDER_SAVED,CI.current(K.i32(p,NAV_STATE),field))
            CI.slider_pointer(K.i32(p,NAV_STATE),field,x,K.f64(p,SLIDER_X),K.f64(p,SLIDER_W))
        elseif capture==15
            source=(data>>24)&Int32(255);rec=SLIDER_RECORDS+(source-Int32(1))*Int32(16)
            K.f64!(p,SLIDER_X,K.f64(p,rec));K.f64!(p,SLIDER_W,K.f64(p,rec+Int32(8)));K.f64!(p,SLIDER_SAVED,(data&Int32(255))==11 ? P.number_at(P.settings_id(Int32(6))) : S.SS.saved_color())
            (data&Int32(255))==11 ? S.slider!(x,K.f64(p,SLIDER_X),K.f64(p,SLIDER_W)) : S.SS.channel_pointer!(data&Int32(255),x,K.f64(p,SLIDER_X),K.f64(p,SLIDER_W))
        elseif capture==TI.KIND
            m=TI.mode(data)
            if m==4 || m==5
                K.f64!(p,SLIDER_SAVED,TI.current(data));TI.pointer(data,x,y)
            elseif m==3 && keyeq(event,:pointerType,Val(:touch))
                K.i32!(p,NAV_MOVED,Int32(0));K.f64!(p,NAV_Y,y);K.f64!(p,NAV_START,TI.current(data))
            end
        elseif capture==18
            WI.start_slider!(index);left,width,lo,hi,isindex=WI.dragbounds()
            K.f64!(p,SLIDER_X,left);K.f64!(p,SLIDER_W,width);K.f64!(p,SLIDER_SAVED,WI.current(data))
            WI.slider(data,K.i32(p,NAV_MANAGER),lo+clamp((x-left)/width,0.0,1.0)*(hi-lo))
        elseif capture==9
            source=(data>>24)&Int32(255);rec=SLIDER_RECORDS+(source-Int32(1))*Int32(16)
            K.f64!(p,SLIDER_X,K.f64(p,rec));K.f64!(p,SLIDER_W,K.f64(p,rec+Int32(8)))
            field=data & Int32(255);which=(data>>8)&Int32(1);K.f64!(p,SLIDER_SAVED,P.number_at(P.gallery_id(which,field)))
            GI.slider_pointer!(which,field,x,K.f64(p,SLIDER_X),K.f64(p,SLIDER_W))
        elseif capture==2
            ctrl=num(event,:ctrlKey)
            @inline paint_canvas_begin!(p,Float32(x),Float32(y),isfinite(ctrl) && ctrl!=0 ? Int32(1) : Int32(0))
        elseif capture==3
            if (data&Int32(255))==4
                rgb=G.paint_get(p,Int32(3));alpha=G.paint_get(p,Int32(12));additive=G.paint_get(p,Int32(13))!=0.0
                Picker.from_rgb!(Int32(2),Base.unsafe_trunc(Int32,rgb),alpha/255.0,additive)
                Picker.toggle!(Int32(2))
            else
                @inline G.paint_ui_pointer(p,Int32(0),Float32(x),Float32(y))
            end
        end
        ident=number(Float64(id));r=call_handle(stage,Val(:setPointerCapture),ident);release(r);release(ident)
        if capture!=11
            focus_canvas(stage)
        end
    else
        phase=cancel ? Int32(3) : up ? Int32(2) : Int32(1)
        if K.i32(p,NAV_TOUCH)==2 && (capture==10 || capture==14 || capture==15 || capture==16) && !cancel && (move || up)
            delta=K.f64(p,NAV_Y)-y
            abs(delta)>4.0 && K.i32!(p,NAV_MOVED,Int32(1))
            if K.i32(p,NAV_MOVED)!=0
                if capture==15
                    field=K.i32(p,PRESSED)&Int32(255)
                    field==11 ? P.set_number!(P.settings_id(Int32(6)),K.f64(p,SLIDER_SAVED)) : S.SS.restore_color!(K.f64(p,SLIDER_SAVED))
                end
                P.set_number!(P.settings_id(Int32(17)),clamp(K.f64(p,NAV_START)+delta,0.0,max(0.0,P.number_at(P.settings_id(Int32(18))))))
                if up; K.i32!(p,NAV_TOUCH,Int32(0));K.i32!(p,CAPTURE,Int32(0));end
                halt(event);invalidate(p);release(stage);return Int32(1)
            end
        end
        if capture==34 && up
            index=top_hit(p,x,y);data=K.i32(p,PRESSED)
            index>=0 && K.i32(p,RECORDS+index*STRIDE+Int32(32))==data && picker_activate!(WI.rowid(data),K.i32(p,NAV_MANAGER))
        elseif capture==33 && !cancel
            data=K.i32(p,PRESSED);part=data&Int32(255);owner=picker_owner(p,(data>>8)&Int32(255))
            if 10<=part<=13 && abs(x-K.f64(p,NAV_START))>3.0
                K.i32!(p,NAV_MOVED,Int32(1))
                scale=Picker.get(owner,Int32(7))==0.0 ? 0.5 : 0.003
                Picker.numeric!(owner,part,K.f64(p,SLIDER_SAVED)+(x-K.f64(p,NAV_START))*scale)
            end
            if part<=3 || up || (10<=part<=13 && K.i32(p,NAV_MOVED)!=0)
                if part==9
                    up && Picker.copy!(owner)
                else
                    Picker.pointer!(owner,part,x,y,K.f64(p,SLIDER_X),K.f64(p,PICKER_Y),K.f64(p,SLIDER_W),K.f64(p,PICKER_H))
                end
                if owner==2
                    G.paint_set(p,Int32(3),Float64(Picker.rgb(owner)))
                    G.paint_set(p,Int32(12),255.0*Picker.get(owner,Int32(4)))
                    G.paint_set(p,Int32(13),Picker.get(owner,Int32(6)))
                elseif owner>=3
                    picker_sync!(owner,K.i32(p,NAV_MANAGER))
                end
            end
            if up && 10<=part<=13 && K.i32(p,NAV_MOVED)==0
                K.i32!(p,PICKER_EDIT_OWNER,owner);K.i32!(p,PICKER_EDIT_PART,part)
                value=Picker.numeric_value(owner,part);linear=Picker.get(owner,Int32(7))!=0.0
                if T.prepare_picker!(value,linear,K.i32(p,NAV_STATE),K.i32(p,INVALIDATE),K.f64(p,SLIDER_X),K.f64(p,PICKER_Y),K.f64(p,SLIDER_W),K.f64(p,PICKER_H))
                    T.start!(Int32(15),stage,x,y)
                    model=T.model(Int32(15));T.portable_text_select!(model,Int32(0),T.pt_i(model,Int32(1)))
                    editor=T.get(T.EDITOR);editor!=0 && T.render_editor!(model,editor)
                end
            end
        elseif capture==GalleryViewport.THUMB && !cancel
            travel=K.f64(p,SLIDER_W)
            travel>0.0 && GalleryViewport.scroll_to!(K.f64(p,NAV_START)+(y-K.f64(p,NAV_Y))*GalleryViewport.limit()/travel)
        elseif capture==29
            travel=K.f64(p,SLIDER_W);limit=P.number_at(P.settings_id(Int32(18)))
            if travel>0.0 && isfinite(limit)
                P.set_number!(P.settings_id(Int32(17)),clamp(K.f64(p,NAV_START)+(y-K.f64(p,NAV_Y))*limit/travel,0.0,max(0.0,limit)))
            end
            up && K.i32!(p,FOCUS,(Int32(16)<<16)|Int32(20))
        elseif capture==28
            PP.resize!(x,y,cancel)
            if up || cancel
                PP.finish!()
                cancel ? window_cursor!(p,stage,Int32(0)) : window_hover!(p,stage,event,x,y)
            end
        elseif capture==SCENE_VIEW
            if move
                q=scene_memory()
                scene_pan(x-K.f64(q,POINT1),y-K.f64(q,POINT1+Int32(8)))
                scene_point!(q,POINT1,x,y)
            end
        elseif (capture==27 || capture==SCENE_COMMAND) && up
            index=top_hit(p,x,y); data=K.i32(p,PRESSED)
            if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==data
                capture==27 ? PP.toggle!(K.i32(p,NAV_STATE),data&Int32(255)) : scene_command!(data&Int32(255))
            end
        elseif capture==DESKTOP_LINK
            if K.i32(p,NAV_TOUCH)!=0 && !cancel
                delta=K.f64(p,NAV_Y)-y
                abs(delta)>4.0 && K.i32!(p,NAV_MOVED,Int32(1))
                if K.i32(p,NAV_MOVED)!=0
                    state=K.i32(p,NAV_STATE);start=K.f64(p,NAV_START);limit=num(state,:welcomeMax)
                    if state>4 && isfinite(start) && isfinite(limit)
                        v=number(clamp(start+delta,0.0,max(0.0,limit)));setprop(state,Val(:welcomeScroll),v);release(v)
                    end
                end
            end
            if up && (K.i32(p,NAV_TOUCH)==0 || K.i32(p,NAV_MOVED)==0)
                index=top_hit(p,x,y); data=K.i32(p,PRESSED)
                if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==data
                    open_link!(data&Int32(255))
                end
            end
            (up || cancel) && K.i32!(p,NAV_MOVED,Int32(0))
        elseif capture==DESKTOP_LINK
            istouch=keyeq(event,:pointerType,Val(:touch)) && nav_welcome(p)
            K.i32!(p,NAV_TOUCH,istouch ? Int32(1) : Int32(0));K.i32!(p,NAV_MOVED,Int32(0))
            if istouch
                start=num(K.i32(p,NAV_STATE),:welcomeScroll)
                K.f64!(p,NAV_Y,y);K.f64!(p,NAV_START,isfinite(start) ? start : 0.0)
            end
        elseif capture==12
            if K.i32(p,NAV_TOUCH)!=0 && !cancel
                delta=K.f64(p,NAV_Y)-y
                abs(delta)>4.0 && K.i32!(p,NAV_MOVED,Int32(1))
                if K.i32(p,NAV_MOVED)!=0
                    start=K.f64(p,NAV_START);limit=P.number_at(P.root_nav_id(Int32(10)))
                    if isfinite(start) && isfinite(limit)
                        P.set_number!(P.root_nav_id(Int32(9)),clamp(start+delta,0.0,max(0.0,limit)))
                    end
                end
            end
            if up && K.i32(p,NAV_MOVED)==0
                index=top_hit(p,x,y)
                if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==K.i32(p,PRESSED)
                    nav_activate(p,K.i32(p,PRESSED))
                end
            end
            (up || cancel) && K.i32!(p,NAV_TOUCH,Int32(0))
        elseif capture==26
            CI.drag(K.i32(p,NAV_STATE),cancel ? Int32(3) : up ? Int32(2) : Int32(1),x)
        elseif capture==25
            field=K.i32(p,PRESSED)&Int32(255)
            if cancel
                CI.slider_value(K.i32(p,NAV_STATE),field,K.f64(p,SLIDER_SAVED))
            else
                CI.slider_pointer(K.i32(p,NAV_STATE),field,x,K.f64(p,SLIDER_X),K.f64(p,SLIDER_W))
            end
        elseif capture==HTTP_BUTTON && up
            index=top_hit(p,x,y)
            if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==K.i32(p,PRESSED)
                @inline HTTP.activate(K.i32(p,NAV_STATE),K.i32(p,NAV_HOST),K.i32(p,INVALIDATE),K.i32(p,PRESSED)&Int32(255))
                window_cursor!(p,stage,Int32(0))
            end
        elseif capture==24 && up
            index=top_hit(p,x,y)
            if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==K.i32(p,PRESSED)
                CI.activate(K.i32(p,NAV_STATE),K.i32(p,PRESSED)&Int32(255))
            end
        elseif capture==14 && up
            index=top_hit(p,x,y)
            if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==K.i32(p,PRESSED)
                settings_activate(p,K.i32(p,PRESSED)&Int32(255))
            end
        elseif capture==15
            field=K.i32(p,PRESSED)&Int32(255)
            if cancel
                field==11 ? P.set_number!(P.settings_id(Int32(6)),K.f64(p,SLIDER_SAVED)) : S.SS.restore_color!(K.f64(p,SLIDER_SAVED))
            else
                field==11 ? S.slider!(x,K.f64(p,SLIDER_X),K.f64(p,SLIDER_W)) : S.SS.channel_pointer!(field,x,K.f64(p,SLIDER_X),K.f64(p,SLIDER_W))
            end
        elseif capture==11 && !cancel
            T.drag!(x,y)
        elseif capture==1 && up
            index=top_hit(p,x,y)
            if index>=0 && allowed_window(p,index,x,y)
                data=K.i32(p,RECORDS+index*STRIDE+Int32(32))
                data==K.i32(p,PRESSED) && choose(p,data & Int32(255),(data>>8)&Int32(1))
            end
        elseif capture==TI.KIND
            data=K.i32(p,PRESSED);m=TI.mode(data)
            if m==4 || m==5
                cancel ? TI.restore(data,K.f64(p,SLIDER_SAVED)) : TI.pointer(data,x,y)
            elseif m==3 && keyeq(event,:pointerType,Val(:touch))
                if cancel
                    TI.restore(data,K.f64(p,NAV_START));K.i32!(p,NAV_MOVED,Int32(0))
                else
                    delta=K.f64(p,NAV_Y)-y
                    abs(delta)>4.0 && K.i32!(p,NAV_MOVED,Int32(1))
                    K.i32(p,NAV_MOVED)!=0 && TI.touch_scroll(data,K.f64(p,NAV_START),delta)
                    if up && K.i32(p,NAV_MOVED)==0
                        index=top_hit(p,x,y)
                        index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==data && TI.activate(data)
                    end
                    up && K.i32!(p,NAV_MOVED,Int32(0))
                end
            elseif up
                index=top_hit(p,x,y)
                if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==data
                    TI.activate(data)
                end
            end
        elseif capture==19 && up
            index=top_hit(p,x,y)
            if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==K.i32(p,PRESSED)
                WI.choose(K.i32(p,PRESSED),K.i32(p,NAV_MANAGER),Int32(0))
            end
        elseif capture==18
            data=K.i32(p,PRESSED);left,width,lo,hi,isindex=WI.dragbounds()
            value=cancel ? K.f64(p,SLIDER_SAVED) : lo+clamp((x-left)/width,0.0,1.0)*(hi-lo)
            WI.slider(data,K.i32(p,NAV_MANAGER),value)
        elseif (capture==17 || capture==WI.PAGE_TAB) && up
            index=top_hit(p,x,y)
            if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==K.i32(p,PRESSED)
                WI.action(K.i32(p,PRESSED),K.i32(p,NAV_MANAGER))
            end
        elseif capture==13 && up
            index=top_hit(p,x,y)
            if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==K.i32(p,PRESSED)
                data=K.i32(p,PRESSED);GD.action((data>>8)&Int32(1),data & Int32(255))
            end
        elseif (capture==8 || capture==10) && up
            index=top_hit(p,x,y)
            if index>=0 && allowed_window(p,index,x,y) && K.i32(p,RECORDS+index*STRIDE+Int32(32))==K.i32(p,PRESSED)
                data=K.i32(p,PRESSED)
                if capture==8
                    (data&Int32(255))==15 ? Picker.toggle!((data>>8)&Int32(1)) : GI.button!((data>>8)&Int32(1),data & Int32(255))
                else
                    GI.sync_theme!()
                end
            end
        elseif capture==9
            data=K.i32(p,PRESSED);which=(data>>8)&Int32(1);field=data & Int32(255)
            if cancel
                GI.slider_value!(which,field,K.f64(p,SLIDER_SAVED))
            else
                GI.slider_pointer!(which,field,x,K.f64(p,SLIDER_X),K.f64(p,SLIDER_W))
            end
        elseif capture==2
            @inline G.paint_pointer(p,phase,Float32(x),Float32(y))
        elseif capture==3
            (K.i32(p,PRESSED)&Int32(255))!=4 && (@inline G.paint_ui_pointer(p,phase,Float32(x),Float32(y)))
        elseif capture==4
            raw_window(cancel ? Int32(4) : up ? Int32(3) : Int32(2),x,y,id,Int32(0))
            if cancel
                window_cursor!(p,stage,Int32(0))
            elseif up
                window_hover!(p,stage,event,x,y)
            end
        end
        (up || cancel) && K.i32!(p,NAV_TOUCH,Int32(0))
        (up || cancel) && K.i32!(p,CAPTURE,Int32(0))
    end
    halt(event);invalidate(p);release(stage);return Int32(1)
end
"""Codepoints in the bundled egui-icons.ttf cmap, none covered by the primary faces."""
@inline icon_codepoint(c::UInt16) = c==0xe618 || c==0xe61f || c==0xe624 || c==0xe625 || c==0xf8ff
@inline function run_kind(c::UInt16,thin::Float64,tab::Float64,icons::Bool)::Int32
    icons && icon_codepoint(c) && return Int32(1)
    kind=T.whitespace_kind(c,thin,tab);return kind==0 ? Int32(0) : kind+Int32(1)
end
@inline function font_pattern(slot::Int32,value::Val)::Int32
    p=memory();h=K.i32(p,slot)
    if h==0
        ctor=global_handle(Val(:RegExp));pattern=str(value);h=BrowserWire.invoke(ctor,pattern)
        release(pattern);release(ctor);K.i32!(p,slot,h)
    end
    return h
end

"""Split a mixed run only when icon metrics differ, retaining painter order and clip width."""
@inline function icon_runs!(ops::Int32,index::Int32,op::Int32,text::Int32,ctx::Int32,
                            size::Float64,baseline::Float64,scale::Float64,offset::Float64,points::Float64,
                            facescale::Float64,faceoffset::Float64,facepoints::Float64,thin::Float64,tab::Float64,icons::Bool)
    raw=BrowserWire.foreign(Val(:wire_pack_text),Int32,text)
    raw==0 && return
    p=Ptr{UInt8}(UInt(reinterpret(UInt32,raw)));n=unsafe_load(Ptr{Int32}(p));units=Ptr{UInt16}(p+4)
    if n<=0
        BrowserWire.foreign(Val(:wire_free),Nothing,raw);return
    end
    found=false
    for j in Int32(1):n
        run_kind(unsafe_load(units,Int(j)),thin,tab,icons)!=0 && (found=true;break)
    end
    if !found
        BrowserWire.foreign(Val(:wire_free),Nothing,raw);return
    end
    mono=num(op,:mono);x=num(op,:tx);limit=num(op,:limit);ink=num(op,:ink)
    if !isfinite(x) || !isfinite(limit) || limit<=0 || !isfinite(ink)
        BrowserWire.foreign(Val(:wire_free),Nothing,raw);return
    end
    obj=global_handle(Val(:Object));cursor=Int32(0);inserted=Int32(0);advance=0.0
    while cursor<n && advance<limit
        kind=run_kind(unsafe_load(units,Int(cursor)+1),thin,tab,icons);isicon=kind==1;last=cursor+Int32(1)
        while last<n && run_kind(unsafe_load(units,Int(last)+1),thin,tab,icons)==kind;last+=Int32(1);end
        a=number(Float64(cursor));b=number(Float64(last));part=call_handle(text,Val(:slice),a,b);release(a);release(b)
        px=size*(isicon ? scale : facescale)
        digit=number(px);digits=call_handle(digit,Val(:toString))
        suffix=isfinite(mono) && mono!=0 ? str(Val(Symbol("px VellumMono, VellumView, VellumIcons, sans-serif"))) : str(Val(Symbol("px VellumView, VellumIcons, sans-serif")))
        font=call_handle(digits,Val(:concat),suffix);setprop(ctx,Val(:font),font)
        space=kind>=2 ? str(Val(Symbol(" "))) : keep(part)
        metrics=call_handle(ctx,Val(:measureText),space);width=num(metrics,:width);release(space)
        release(metrics);release(font);release(suffix);release(digits);release(digit)
        isfinite(width) && width>=0 || (width=0.0)
        if kind>=2
            advance+=width*Float64(last-cursor)*(kind==2 ? thin : tab);release(part);cursor=last;continue
        end
        clone=BrowserWire.invoke(obj);release(call_handle(obj,Val(:assign),clone,op));setprop(clone,Val(:text),part)
        xx=number(x+advance);yy=number(baseline+(isicon ? size*offset+points : size*faceoffset+facepoints));ss=number(px);ll=number(max(0.0,limit-advance))
        setprop(clone,Val(:tx),xx);setprop(clone,Val(:ty),yy);setprop(clone,Val(:px),ss);setprop(clone,Val(:limit),ll)
        at=number(Float64(index+inserted));zero=number(0.0);release(call_handle(ops,Val(:splice),at,zero,clone))
        release(zero);release(at);release(ll);release(ss);release(yy);release(xx);release(clone);release(part)
        advance+=width;inserted+=Int32(1);cursor=last
    end
    at=number(Float64(index+inserted));one=number(1.0);release(call_handle(ops,Val(:splice),at,one));release(one);release(at)
    release(obj);BrowserWire.foreign(Val(:wire_free),Nothing,raw);return
end

"""Apply the supported family metrics to the finished browser text operations.

The browser's existing `mono` flag selects the bundled Hack face; all other
text uses the proportional fallback stack. Canvas owns glyph rasterization.
"""
@inline function font_metrics!(scene::Int32,state::Int32)
    ps=P.number_at(Int32(104));ms=P.number_at(Int32(105))
    po=P.number_at(Int32(106));mo=P.number_at(Int32(107))
    pp=P.number_at(Int32(111));mp=P.number_at(Int32(112))
    iconscale=P.number_at(Int32(199));iconoffset=P.number_at(Int32(200));iconpoints=P.number_at(Int32(201))
    pthin=P.number_at(Int32(202));ptab=P.number_at(Int32(203));mthin=P.number_at(Int32(204));mtab=P.number_at(Int32(205))
    isfinite(pthin) && pthin>0 || (pthin=0.0);isfinite(ptab) && ptab>0 || (ptab=0.0)
    isfinite(mthin) && mthin>0 || (mthin=0.0);isfinite(mtab) && mtab>0 || (mtab=0.0)
    isfinite(ps) && ps>0 || (ps=1.0);isfinite(ms) && ms>0 || (ms=1.0)
    isfinite(po) || (po=0.0);isfinite(mo) || (mo=0.0)
    isfinite(pp) || (pp=0.0);isfinite(mp) || (mp=0.0)
    isfinite(iconscale) && iconscale>0 || (iconscale=1.0);isfinite(iconoffset) || (iconoffset=0.0);isfinite(iconpoints) || (iconpoints=0.0)
    iconchange=iconscale!=1.0 || iconoffset!=0.0 || iconpoints!=0.0
    facechange=ps!=1.0 || ms!=1.0 || po!=0.0 || mo!=0.0 || pp!=0.0 || mp!=0.0
    ps==1.0 && ms==1.0 && po==0.0 && mo==0.0 && pp==0.0 && mp==0.0 && !iconchange && pthin==0.0 && ptab==0.0 && mthin==0.0 && mtab==0.0 && return nothing
    ops=child(scene,:ops);n=Base.unsafe_trunc(Int32,num(ops,:length))
    ctx=child(state,:measure)
    regex=iconchange || facechange ? font_pattern(BASE+Int32(168),Val(Symbol("[\t\u2009\u202f\ue618\ue61f\ue624\ue625\uf8ff]"))) : font_pattern(BASE+Int32(164),Val(Symbol("[\t\u2009\u202f]")))
    for i in n-Int32(1):-Int32(1):Int32(0)
        op=arrayget(ops,i);text=child(op,:text)
        if text!=Int32(2) && text!=Int32(4) && num(text,:length)>0.0 &&
           num(op,:roundflag)==0.0 && num(op,:shadow)==0.0
            matched=call_handle(regex,Val(:test),text);special=matched==Int32(6);release(matched)
            if !special && !facechange
                release(text);release(op);continue
            end
            size=num(op,:px);baseline=num(op,:ty);mono=num(op,:mono)
            if isfinite(size) && size>0 && isfinite(baseline)
                scale=isfinite(mono) && mono!=0 ? ms : ps
                offset=isfinite(mono) && mono!=0 ? mo : po
                points=isfinite(mono) && mono!=0 ? mp : pp
                thin=isfinite(mono) && mono!=0 ? mthin : pthin;tab=isfinite(mono) && mono!=0 ? mtab : ptab
                if scale!=1.0
                    a=number(size*scale);setprop(op,Val(:px),a);release(a)
                end
                if offset!=0.0 || points!=0.0
                    b=number(baseline+size*offset+points);setprop(op,Val(:ty),b);release(b)
                end
                icons=iconchange || scale!=1.0 || offset!=0.0 || points!=0.0
                special && ctx!=Int32(2) && ctx!=Int32(4) && icon_runs!(ops,i,op,text,ctx,size,baseline,iconscale,iconoffset,iconpoints,scale,offset,points,thin,tab,icons)
            end
        end
        release(text);release(op)
    end
    release(ctx);release(ops);return nothing
end
@inline function picker_swatch_match(op::Int32,x::Float64,y::Float64,w::Float64,h::Float64)::Bool
    rounded=num(op,:roundflag)==1.0 && abs(num(op,:tx)-x)<0.1 && abs(num(op,:ty)-y)<0.1 && abs(num(op,:px)-w)<0.1 && abs(num(op,:limit)-h)<0.1
    square=num(op,:roundflag)==0.0 && abs(num(op,:x)-x)<0.1 && abs(num(op,:y)-y)<0.1 && abs(num(op,:w)-w)<0.1 && abs(num(op,:h)-h)<0.1
    return rounded || square
end
@inline function picker_swatch!(ops::Int32,which::Int32,x::Float64,y::Float64,w::Float64,h::Float64)
    n=Base.unsafe_trunc(Int32,num(ops,:length));anchor=Int32(-1)
    cached=Base.unsafe_trunc(Int32,Picker.get(which,Int32(13)))-Int32(1)
    if 0<=cached<n
        op=arrayget(ops,cached);picker_swatch_match(op,x,y,w,h) && (anchor=cached);release(op)
    end
    for i in Int32(0):(anchor<0 ? n-Int32(1) : Int32(-1))
        op=arrayget(ops,i)
        if picker_swatch_match(op,x,y,w,h)
            anchor=i
        end
        release(op)
    end
    Picker.set!(which,Int32(13),Float64(anchor+Int32(1)))
    anchor<0 && return nothing
    PickerPaint.swatch!(ops,which,x,y,w,h)
    total=Base.unsafe_trunc(Int32,num(ops,:length));count=total-n
    for i in Int32(0):count-Int32(1)
        op=arrayget(ops,n+i);arraydelete(ops,n+i)
        at=number(Float64(anchor+Int32(1)+i));zero=number(0.0)
        result=call_handle(ops,Val(:splice),at,zero,op)
        release(result);release(zero);release(at);release(op)
    end
    return nothing
end
"""Find the active picker's anchor in the laid-out scene before recording hits."""
@inline function picker_paint!(model::Int32,state::Int32,manager::Int32,width::Float64,height::Float64)
    hits=child(model,:hits);n=Base.unsafe_trunc(Int32,num(hits,:length))
    activewin=Int32(0);active=Int32(-1);ax=0.0;ay=0.0;aw=0.0;ah=0.0
    for i in Int32(0):n-Int32(1)
        hit=arrayget(hits,i)
        which=keyeq(hit,:key,Val(:colorOpen)) ? choicewin(hit) : keyeq(hit,:key,Val(Symbol("app-paint-color"))) ? Int32(2) : Int32(-1)
        spec=Int32(0)
        if which<0
            spec,row=picker_spec(manager,hit);row>=0 && (which=row+Int32(3))
        end
        if spec!=0
            win=child(hit,:win);picker_load!(which,spec,win);release(win)
        end
        if which==2 && Picker.get(which,Int32(0))==0.0
            packed=G.paint_get(memory(),Int32(3));alpha=G.paint_get(memory(),Int32(12));additive=G.paint_get(memory(),Int32(13))!=0.0
            if isfinite(packed) && isfinite(alpha)
                color=Base.unsafe_trunc(Int32,packed)
                if color!=Picker.rgb(which) || abs(Picker.get(which,Int32(4))*255.0-alpha)>0.5 || (Picker.get(which,Int32(6))!=0.0)!=additive
                    Picker.from_rgb!(which,color,alpha/255.0,additive)
                end
            end
        end
        if which>=0
            ops=child(model,:ops)
            picker_swatch!(ops,which,num(hit,:x),num(hit,:y),num(hit,:w),num(hit,:h))
            release(ops)
        end
        spec!=0 && release(spec)
        if which>=0 && Picker.get(which,Int32(0))!=0.0
            activewin!=0 && release(activewin)
            activewin=child(hit,:win);active=which
            ax=num(hit,:x);ay=num(hit,:y);aw=num(hit,:w);ah=num(hit,:h)
        end
        release(hit)
    end
    if activewin!=0
        PickerPaint.draw!(model,state,active,activewin,ax,ay,aw,ah,width,height);release(activewin)
    end
    release(hits);return nothing
end
include("portable_surface_sheen.jl")
include("portable_design.jl")
"""Run the original scene, retain its unmodified hit order, and remove migrated DOM hit projections."""
function sceneDriver(scene::Int32,manager::Int32,state::Int32,width::Float64,height::Float64)::Int32
    p=memory()
    retain!(p,NAV_STATE,state);retain!(p,NAV_MANAGER,manager)
    Modal.set_scale!(state,width,height)
    K.f64!(p,NAV_WIDTH,width);K.f64!(p,NAV_HEIGHT,height)
    demo=num(state,:demo);is_demo=isfinite(demo) && demo!=0.0
    if is_demo
        Options.apply_display!(K.i32(p,NAV_HOST),state,width,height)
        PP.prepare!(state,width,height)
        wp=WM.wmstate()
        inset=PP.window_inset(width,height,WM.pw_load(wp,4),PP.toolbar_height(),PP.readslot(PP.SCALE))
        WM.portable_window_viewport!(wp,width,height,inset)
        T.sync!(state)
    else
        T.get(T.FOCUSED)!=15 && T.close!()
    end
    panel=num(state,:panelOnly);window_enabled=(!isfinite(panel) || panel==0.0) && (!is_demo || keyeq(state,:app,Val(:demos)))
    K.i32!(p,WINDOW_ENABLED,window_enabled ? Int32(1) : Int32(0))
    wp=WM.wmstate()
    WM.pw_store!(wp,21,is_demo ? P.number_at(Int32(96)) : 0.0)
    WM.pw_store!(wp,22,is_demo ? P.number_at(Int32(97)) : 0.0)
    w=number(width);h=number(height);result=Options.layout(scene,manager,state,w,h,is_demo);release(w);release(h)
    is_demo && (@inline C.patch_choices(result,state,manager))
    picker_paint!(result,state,manager,width,height)
    K.i32(p,WINDOW_ENABLED)!=0 && chrome_paint(result)
    scheduler=child(state,:diagnosticInvalidate);retain!(p,INVALIDATE,scheduler);release(scheduler)
    windows=child(manager,:windows);nw=Base.unsafe_trunc(Int32,num(windows,:length));K.i32!(p,WINCOUNT,Int32(0))
    if nw<=128
        for i in Int32(0):nw-Int32(1)
            win=arrayget(windows,i);opened=num(win,:open)
            if isfinite(opened) && opened!=0
                n=K.i32(p,WINCOUNT);o=WINDOWS+n*WINSTRIDE
                K.f64!(p,o,num(win,:x));K.f64!(p,o+Int32(8),num(win,:y));K.f64!(p,o+Int32(16),num(win,:w))
                collapsed=num(win,:collapsed);extent=isfinite(collapsed) && collapsed!=0 ? num(win,:titleHeight) : num(win,:h)
                K.f64!(p,o+Int32(24),extent)
                ident=num(win,:interactionId)
                K.i32!(p,o+Int32(32),isfinite(ident) ? Base.unsafe_trunc(Int32,ident) : Int32(-1));K.i32!(p,WINCOUNT,n+Int32(1))
            end
            release(win)
        end
    end
    release(windows)
    if is_demo && P.bool_at(P.DESIGN_SELECTED)
        glass_stream!(result,false,width,height,false,false)
    elseif !is_demo && P.bool_at(P.DESIGN_CONFIGURED)
        glass_stream!(result,true,width,height,keyeq(state,:theme,Val(:dark)),num(state,:panelOnly)!=0.0)
    end
    hits=child(result,:hits);n=Base.unsafe_trunc(Int32,num(hits,:length));K.i32!(p,COUNT,Int32(0))
    if n<=LIMIT && nw<=128
        consumer_ready=WI.prepare!(n);table_ready=TI.prepare!(n)
        slidercount=Int32(0)
        for i in Int32(0):n-Int32(1)
            hit=arrayget(hits,i);o=RECORDS+i*STRIDE
            K.f64!(p,o,num(hit,:x));K.f64!(p,o+Int32(8),num(hit,:y));K.f64!(p,o+Int32(16),num(hit,:w));K.f64!(p,o+Int32(24),num(hit,:h))
            table=table_ready ? (@inline TI.classify(hit,i)) : Int32(0)
            picker=Picker.classify(hit)
            spec,row=picker==0 ? picker_spec(manager,hit) : (Int32(0),Int32(-1))
            spec!=0 && release(spec)
            row>=0 && (picker=Int32(14))
            consumer=picker!=0 ? Int32(0) : table!=0 ? table : (@inline WI.classify(hit,manager))
            if consumer!=0 && ((consumer>>16)&Int32(255))==18 && (!consumer_ready || !WI.geometry!(i,hit,consumer,manager))
                consumer=Int32(0)
            end
            nav=is_demo ? N.classify(hit,manager) : Int32(0)
            setting=is_demo ? S.classify(hit) : Int32(0)
            clock=is_demo ? CI.classify(hit,state) : Int32(0)
            http=is_demo ? HTTP.classify(hit,state) : Int32(0)
            kind=row>=0 ? Int32(34) : picker!=0 ? Int32(33) : consumer!=0 ? ((consumer>>16)&Int32(255)) : nav!=0 ? Int32(12) : clock==4 ? Int32(26) : clock>=10 ? Int32(25) : clock!=0 ? Int32(24) : http!=0 ? (num(hit,:disabled)==1.0 ? Int32(7) : HTTP_BUTTON) : (setting==11 || 96<=setting<=98) ? Int32(15) : setting==20 ? Int32(16) : setting==21 ? Int32(29) : setting!=0 ? Int32(14) : managed(hit,state);which=choicewin(hit)
            if kind==33
                owner=num(hit,:pickerOwner)
                which=isfinite(owner) ? (owner>=3.0 ? Int32(3) : Base.unsafe_trunc(Int32,owner)) : (which<0 ? Int32(2) : which)
                if 10<=picker<=13 && T.get(T.FOCUSED)==15 && picker==K.i32(p,PICKER_EDIT_PART) && picker_owner(p,which)==K.i32(p,PICKER_EDIT_OWNER)
                    T.capture!(hit,Int32(15))
                end
            end
            id=kind==HTTP_BUTTON ? http : kind==33 ? picker : kind==12 ? nav&Int32(255) : (kind==24 || kind==25 || kind==26) ? clock : (kind==14 || kind==15 || kind==16 || kind==29) ? setting : kind==1 ? choiceid(hit) : kind==3 ? paintid(hit) : (kind==8 || kind==9) ? galleryfield(hit) : kind==11 ? T.managed(hit,state) : kind==13 ? GD.classify(hit) : Int32(0)
            if kind==37
                id=keyeq(hit,:key,Val(Symbol("modal-open-user"))) ? Int32(1) : Int32(2)
            elseif kind==27
                id=keyeq(hit,:key,Val(Symbol("demo-panel-top"))) ? Int32(1) : keyeq(hit,:key,Val(Symbol("demo-panel-left"))) ? Int32(2) : Int32(3)
            elseif kind==DESKTOP_LINK
                id=@inline desktop_link_id(hit);remember_link!(hit,id)
            elseif kind==SCENE_COMMAND
                id=keyeq(hit,:key,Val(:scrollZoom)) ? Int32(1) : Int32(2)
            end
            kind==11 && T.capture!(hit,id)
            family=kind==12 ? (nav>>8)&Int32(255) : kind==1 ? choicefamily(hit) : kind==8 && id==7 ? (keyeq(hit,:key,Val(:click)) ? Int32(1) : Int32(2)) : Int32(0)
            if kind==9 || kind==15 || kind==25
                slidercount+=Int32(1)
                if slidercount<=SLIDER_LIMIT
                    left=num(hit,:sourceX);span=num(hit,:sourceW);slot=SLIDER_RECORDS+(slidercount-Int32(1))*Int32(16)
                    K.f64!(p,slot,isfinite(left) ? left : K.f64(p,o))
                    K.f64!(p,slot+Int32(8),isfinite(span) ? span : K.f64(p,o+Int32(16)))
                    family=slidercount
                end
            end
            packed=kind==34 ? ((row>>16)<<24)|(kind<<16)|(row&Int32(65535)) : consumer!=0 ? consumer : (family<<24)|(kind<<16)|((which<0 ? Int32(0) : which)<<8)|id
            K.i32!(p,o+Int32(32),packed)
            windowid=Int32(-1)
            if kind!=33 && !keyeq(hit,:win,Val(Symbol("")))
                name=child(hit,:win);window=call_handle(manager,Val(:get),name)
                if window>4
                    ident=num(window,:interactionId)
                    isfinite(ident) && (windowid=Base.unsafe_trunc(Int32,ident))
                end
                release(window);release(name)
            end
            K.i32!(p,o+Int32(36),windowid);release(hit)
        end
        if slidercount<=SLIDER_LIMIT
            K.i32!(p,COUNT,n)
            tm=TI.geth(Int32(3))
            if tm!=0
                trow=TI.geth(Int32(4));tid=TI.geth(Int32(5))
                for j in Int32(0):n-Int32(1)
                    packed=K.i32(p,RECORDS+j*STRIDE+Int32(32))
                    if ((packed>>16)&Int32(255))==TI.KIND && TI.matches(packed,tm,trow,tid)
                        K.i32!(p,FOCUS,packed);K.i32!(p,FOCUS_INDEX,j+Int32(1))
                        TI.puth!(Int32(3),Int32(0));break
                    end
                end
            end
            if !Modal.active()
                append_input_focus(p,result)
                append_hover!(p,result,hits)
            end
            if Modal.active() && Modal.top()==1 && T.get(T.FOCUSED)==16
                fx,fy,fw,fh=Modal.field_bounds(width,height);T.modal_geometry!(fx,fy,fw,fh)
            else
                T.paint!(result)
            end
            snapshot=call_handle(hits,Val(:slice));retain!(p,LAST_HITS,snapshot);release(snapshot)
            i=n-Int32(1)
            while i>=0
                data=K.i32(p,RECORDS+i*STRIDE+Int32(32))
                (Modal.active() || ((data>>16)&Int32(255))!=0) && arraydelete(hits,i)
                i-=Int32(1)
            end
        end
    else
        oldhits=K.i32(p,LAST_HITS);oldhits!=0 && release(oldhits);K.i32!(p,LAST_HITS,Int32(0))
    end
    release(hits)
    if is_demo
        font_metrics!(result,state)
        Modal.paint!(result,state,width,height)
    end
    return result
end
"""Wrap the borrowed scene callback using the standard Embind Function.bind."""
function bindScene(scene::Int32)::Int32
    wrapper=module_handle(Val(:sceneDriver));undefined=global_handle(Val(:undefined))
    result=call_handle(wrapper,Val(:bind),undefined,scene);release(undefined);release(wrapper);return result
end
@inline function listener(stage::Int32,kind::Val,callback::Int32,method::Val)
    name=str(kind);capture=number(1.0);result=call_handle(stage,method,name,callback,capture)
    release(result);release(capture);release(name);return nothing
end
@inline function listeners(stage::Int32,callback::Int32,method::Val)
    listener(stage,Val(:pointerdown),callback,method);listener(stage,Val(:pointermove),callback,method)
    listener(stage,Val(:pointerup),callback,method);listener(stage,Val(:pointercancel),callback,method)
    listener(stage,Val(:lostpointercapture),callback,method);listener(stage,Val(:keydown),callback,method);listener(stage,Val(:keyup),callback,method);listener(stage,Val(:focusout),callback,method)
    listener(stage,Val(:wheel),callback,method);listener(stage,Val(:pointerleave),callback,method);listener(stage,Val(:dblclick),callback,method);listener(stage,Val(:click),callback,method)
    return nothing
end
const STAGE=BASE+Int32(24)
"""Remove listeners and owned Embind handles when the document is unloaded."""
function inputClose(event::Int32)::Int32
    Modal.put(Int32(7),Int32(0));Modal.put(Int32(5),Int32(0))
    p=memory();stage=K.i32(p,STAGE)
    if keyeq(event,:type,Val(:blur))
        target=child(event,:target);window=global_handle(Val(:window))
        iswindow=(BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,target,window)&1)!=0
        release(window);release(target)
        iswindow || return Int32(0)
    end
    stage!=0 && window_cursor!(p,stage,Int32(0))
    cancel_hover!(p)
    T.close!()
    q=scene_memory(); K.i32!(q,TOUCH1,Int32(0));K.i32!(q,TOUCH2,Int32(0))
    capture=K.i32(p,CAPTURE)
    if capture==28
        PP.resize!(0.0,0.0,true);PP.finish!()
    elseif capture==2
        @inline G.paint_pointer(p,Int32(3),0f0,0f0)
    elseif capture==3
        @inline G.paint_ui_pointer(p,Int32(3),0f0,0f0)
    elseif capture==4
        raw_window(Int32(4),0.0,0.0,K.i32(p,POINTER),Int32(0))
    elseif capture==26
        CI.drag(K.i32(p,NAV_STATE),Int32(3),0.0)
    elseif capture==25
        CI.slider_value(K.i32(p,NAV_STATE),K.i32(p,PRESSED)&Int32(255),K.f64(p,SLIDER_SAVED))
    elseif capture==15
        field=K.i32(p,PRESSED)&Int32(255)
        field==11 ? P.set_number!(P.settings_id(Int32(6)),K.f64(p,SLIDER_SAVED)) : S.SS.restore_color!(K.f64(p,SLIDER_SAVED))
    elseif capture==9
        data=K.i32(p,PRESSED);GI.slider_value!((data>>8)&Int32(1),data & Int32(255),K.f64(p,SLIDER_SAVED))
    end
    K.i32!(p,CAPTURE,Int32(0))
    if keyeq(event,:type,Val(:blur))
        K.i32!(p,FOCUS,Int32(0));K.i32!(p,FOCUS_INDEX,Int32(0))
        invalidate(p);return Int32(0)
    end
    persisted=num(event,:persisted)
    if isfinite(persisted) && persisted!=0
        K.i32!(p,FOCUS,Int32(0));K.i32!(p,FOCUS_INDEX,Int32(0))
        invalidate(p);return Int32(0)
    end
    if stage!=0
        callback=module_handle(Val(:inputEvent));listeners(stage,callback,Val(:removeEventListener));release(callback)
    end
    window=global_handle(Val(:window));callback=module_handle(Val(:inputClose))
    listener(window,Val(:pagehide),callback,Val(:removeEventListener));listener(window,Val(:blur),callback,Val(:removeEventListener))
    release(callback);release(window)
    value=K.i32(p,INVALIDATE);value!=0 && release(value);K.i32!(p,INVALIDATE,Int32(0))
    K.i32!(p,COUNT,Int32(0))
    oldhits=K.i32(p,LAST_HITS);oldhits!=0 && release(oldhits);K.i32!(p,LAST_HITS,Int32(0))
    K.i32!(p,PRESSED,Int32(0));K.i32!(p,FOCUS,Int32(0))
    value=K.i32(p,STAGE);value!=0 && release(value);K.i32!(p,STAGE,Int32(0))
    value=K.i32(p,NAV_STATE);value!=0 && release(value);K.i32!(p,NAV_STATE,Int32(0))
    value=K.i32(p,NAV_MANAGER);value!=0 && release(value);K.i32!(p,NAV_MANAGER,Int32(0))
    PickerPaint.reset!()
    value=K.i32(p,NAV_HOST);value!=0 && release(value);K.i32!(p,NAV_HOST,Int32(0))
    K.i32!(p,CAPTURE,Int32(0));return Int32(0)
end
"""Register one raw stage listener before the borrowed viewer driver starts."""
function hostDriver(driver::Int32,host::Int32)::Int32
    p=memory();stage=child(host,:stage);retain!(p,STAGE,stage);T.own!(T.STAGE,stage);retain!(p,NAV_HOST,host)
    callback=module_handle(Val(:inputEvent));listeners(stage,callback,Val(:addEventListener));release(callback)
    window=global_handle(Val(:window));close=module_handle(Val(:inputClose));listener(window,Val(:pagehide),close,Val(:addEventListener));listener(window,Val(:blur),close,Val(:addEventListener))
    release(close);release(window);release(stage)
    return BrowserWire.invoke(driver,host)
end
function bindHost(driver::Int32)::Int32
    wrapper=module_handle(Val(:hostDriver));undefined=global_handle(Val(:undefined))
    result=call_handle(wrapper,Val(:bind),undefined,driver);release(undefined);release(wrapper);return result
end
end
