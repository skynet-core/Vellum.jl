"""Julia drawing and actions for the stock Settings window."""
module PortableSettings
using ..BrowserWire
using ..PortableProperties
using ..PortableNavigation
using ..PortableSettingsTypography
using ..PortableSettingsStyle
using ..PortableSettingsHover
using ..PortableSettingsExtra
const H=PortableSettingsHover;const TY=PortableSettingsTypography;const P=PortableProperties;const N=PortableNavigation;const SS=PortableSettingsStyle;const SE=PortableSettingsExtra
@inline flag(i::Integer)=P.bool_at(P.settings_id(Int32(i)))
@inline scalar(i::Integer)=P.number_at(P.settings_id(Int32(i)))
@inline function hit(p::Int32,k::Val,t::Val,label::Val,x::Float64,y::Float64,w::Float64,h::Float64)
    a=str(k);b=str(t);v=str(Val(Symbol("")));l=str(label);xx=number(x);yy=number(y);ww=number(w);hh=number(h)
    result=call_handle(p,Val(:hit),a,b,v,l,xx,yy,ww,hh)
    release(a);release(b);release(v);release(l);release(xx);release(yy);release(ww);release(hh);return result
end
@inline function glyph(p::Int32,cp::Float64,vs::Bool,x::Float64,y::Float64,px::Float64,color::Float64,width::Float64)
    string=global_handle(Val(:String));c=number(cp)
    if vs
        v=number(65039.0);text=call_handle(string,Val(:fromCodePoint),c,v);release(v)
    else
        text=call_handle(string,Val(:fromCodePoint),c)
    end
    a=number(x);b=number(y);d=number(px);e=number(color);f=number(width)
    release(call_handle(p,Val(:text),text,a,b,d,e,f));release(f);release(e);release(d);release(b);release(a);release(text);release(c);release(string);nothing
end
@inline function heading(p,k::Val,label::Val,icon::Float64,variation::Bool,open::Bool,x,y,w,z,ink)
    glyph(p,open ? 9662.0 : 9656.0,false,x+12z,y+15z,13z,ink,12z)
    glyph(p,icon,variation,x+27z,y+15z,13z,ink,20z);TY.text(p,TY.HEADING,label,x+48z,y+15z,13z,ink,w-56z)
    h=hit(p,k,Val(:button),label,x+8z,y,w-16z,21z);release(h);nothing
end
@inline function button(p,k::Val,label::Val,x,y,w,z,control,ink)
    call_method(p,:round,x,y+z,w,20z,4z,control);TY.text(p,TY.BUTTON,label,x+6z,y+15z,12z,ink,w-12z)
    h=hit(p,k,Val(:button),label,x,y,w,22z);release(h);nothing
end
@inline function theme(p,k::Val,label::Val,icon::Float64,variation::Bool,active::Bool,x,y,z,ink,selection)
    active && call_method(p,:round,x,y+z,79z,20z,4z,selection)
    glyph(p,icon,variation,x+4z,y+15z,13z,ink,16z);call_method(p,:text,label,x+22z,y+14z,12z,ink,56z)
    h=hit(p,k,Val(:radio),label,x,y,82z,21z)
    flag=number(active ? 1.0 : 0.0);setprop(h,Val(:checked),flag);release(flag)
    release(h);nothing
end
@inline function alignment(p,k::Val,label::Val,active::Bool,x,y,z,ink,control)
    call_method(p,:round,x,y+3z,13z,13z,7z,control);active && call_method(p,:round,x+4z,y+7z,5z,5z,3z,ink)
    call_method(p,:text,label,x+17z,y+14z,12z,ink,55z);h=hit(p,k,Val(:radio),label,x,y,72z,21z)
    flag=number(active ? 1.0 : 0.0);setprop(h,Val(:checked),flag);release(flag)
    release(h);nothing
end
@inline function renderer(p,k::Val,label::Val,active::Bool,x,y,w,z,ink,control,selection)
    call_method(p,:round,x,y+z,w-3z,20z,4z,active ? selection : control)
    call_method(p,:text,label,x+4z,y+15z,12z,ink,w-8z);h=hit(p,k,Val(:button),label,x,y,w-3z,21z);release(h);nothing
end
include("settings_scroll_animation.jl")

@inline function draw(p::Int32,win::Int32,state::Int32)::Int32
    keyeq(win,:key,Val(:settings)) || return Int32(0)
    window=global_handle(Val(:window));width=num(window,:innerWidth);release(window)
    base=num(state,:hostTextSize)/16.0;z=width<840.0 ? 1.0 : max(1.0,min(1.35,width/1920.0))*base
    x=num(win,:x);y=num(win,:y);w=num(win,:w);h=num(win,:h);title=num(win,:titleHeight)
    colors=child(p,:c);ink=num(colors,:text);muted=num(colors,:muted);border=num(colors,:border);control=num(colors,:control);selection=num(colors,:selection)
    scroll_frame!(state)
    total=139.0+(flag(1) ? SE.font_height() : 0.0)+(flag(2) ? 154.0 : 0.0)+(flag(3) ? 75.0+(P.bool_at(Int32(172)) ? 120.0 : 0.0)+SS.height()+TY.height()+H.height()+24.0+(P.bool_at(SCROLL_GROUP) ? 66.0 : 0.0) : 0.0)+(flag(4) ? 74.0 : 0.0)+(flag(5) ? 40.0 : 0.0)
    maxscroll=max(0.0,total*z-(h-title-12z));scroll=clamp(scalar(17),0.0,maxscroll)
    P.set_number!(P.settings_id(Int32(18)),maxscroll);P.set_number!(P.settings_id(Int32(17)),scroll)
    item=hit(p,Val(Symbol("settings-scroll")),Val(Symbol("settings-scroll")),Val(Symbol("Scroll settings")),x+2z,y+title,w-4z,h-title-2z);release(item)
    sy=y+title+7z-scroll
    heading(p,Val(:font),Val(Symbol("Font tweak")),128288.0,false,flag(1),x,sy,w,z,ink);sy+=23z
    if flag(1)
        sy=SE.fonts(p,x,sy,w,z,ink,control)
    end
    call_method(p,:rect,x+10z,sy,w-20z,1z,border);sy+=6z
    heading(p,Val(:options),Val(:Options),9881.0,true,flag(2),x,sy,w,z,ink);sy+=23z
    if flag(2)
        sy=SE.options(p,x,sy,w,z,ink,control)
    end
    call_method(p,:rect,x+10z,sy,w-20z,1z,border);sy+=6z
    heading(p,Val(:style),Val(:Style),127889.0,false,flag(3),x,sy,w,z,ink);sy+=23z
    if flag(3)
        theme(p,Val(Symbol("theme-system")),Val(:System),128187.0,false,keyeq(state,:theme,Val(:system)),x+29z,sy,z,ink,selection)
        theme(p,Val(Symbol("theme-dark")),Val(:Dark),127769.0,false,keyeq(state,:theme,Val(:dark)),x+114z,sy,z,ink,selection)
        theme(p,Val(Symbol("theme-light")),Val(:Light),9728.0,true,keyeq(state,:theme,Val(:light)),x+199z,sy,z,ink,selection);sy+=27z
        call_method(p,:round,x+29z,sy+3z,13z,13z,3z,control);P.bool_at(P.ROOT_SYNC) && call_method(p,:check,x+29z,sy+3z,13z,ink)
        gap=P.number_at(Int32(240));isfinite(gap) || (gap=6.0)
        sync=handle(state,Val(:syncCaption));a=number(x+(42+gap)*z);b=number(sy+14z);c=number(12z);d=number(ink);e=number(max(0.0,w-(52+gap)*z))
        release(call_handle(p,Val(:text),sync,a,b,c,d,e));release(e);release(d);release(c);release(b);release(a);release(sync)
        item=hit(p,Val(Symbol("sync-theme")),Val(:checkbox),Val(Symbol("Sync with system theme")),x+25z,sy,w-40z,22z)
        sync_flag=number(P.bool_at(P.ROOT_SYNC) ? 1.0 : 0.0);setprop(item,Val(:checked),sync_flag);release(sync_flag);release(item);sy+=24z
        sy=SS.row(p,Val(:style_design),Val(:Design),P.bool_at(P.DESIGN_SELECTED) ? (P.bool_at(P.DESIGN_CUSTOM) ? Val(:Custom) : Val(Symbol("Liquid Glass"))) : Val(:Classic),x+29z,sy,max(0.0,w-44z),z,ink,control)
        sy=TY.overrides(p,x+29z,sy,max(0.0,w-44z),z,ink,control)
        sy=H.draw(p,x+29z,sy,max(0.0,w-44z),z,ink,control)
        sy=TY.draw(p,x+29z,sy,max(0.0,w-44z),z,ink,control)
        sy=SS.draw(p,state,x,sy,w,z,ink,control,selection)
        sy=scroll_rows(p,x,sy,w,z,ink,control)
        heading(p,Val(:settings_gallery),Val(:Gallery),127912.0,false,P.bool_at(Int32(172)),x,sy,w,z,ink);sy+=24z
        if P.bool_at(Int32(172))
        call_method(p,:text,Val(Symbol("Text scale")),x+29z,sy+15z,12z,ink,80z)
        left=x+112z;span,rail=SS.slider_geometry(w,z)
        call_method(p,:round,left,sy+10.5z-rail/2,span,rail,rail/2,control)
        lo=scalar(7);hi=scalar(8);current=scalar(6);frac=hi>lo ? clamp((current-lo)/(hi-lo),0.0,1.0) : 0.0
        call_method(p,:round,left+frac*(span-10z),sy+3z,10z,15z,4z,border)
        item=hit(p,Val(Symbol("text-scale")),Val(:slider),Val(Symbol("Text scale")),left,sy,span,22z);release(item)
        value=number(current);digits=call_handle(value,Val(:toString));percent=str(Val(Symbol("%")));text=call_handle(digits,Val(:concat),percent)
        a=number(x+w-49z);b=number(sy+15z);c=number(12z);d=number(ink);e=number(45z)
        release(call_handle(p,Val(:text),text,a,b,c,d,e));release(e);release(d);release(c);release(b);release(a);release(text);release(percent);release(digits);release(value);sy+=24z
        call_method(p,:text,Val(Symbol("Gallery welcome alignment")),x+29z,sy+15z,12z,ink,w-40z);sy+=24z
        alignment(p,Val(Symbol("text-align-left")),Val(:Left),keyeq(state,:textAlign,Val(:Left)),x+29z,sy,z,ink,control)
        alignment(p,Val(Symbol("text-align-center")),Val(:Center),keyeq(state,:textAlign,Val(:Center)),x+104z,sy,z,ink,control)
        alignment(p,Val(Symbol("text-align-right")),Val(:Right),keyeq(state,:textAlign,Val(:Right)),x+179z,sy,z,ink,control);sy+=24z
            button(p,Val(Symbol("reset-text-scale")),Val(Symbol("Reset text scale")),x+29z,sy,128z,z,control,ink);sy+=24z
            button(p,Val(Symbol("reset-alignment")),Val(Symbol("Reset alignment")),x+29z,sy,128z,z,control,ink);sy+=24z
        end
    end
    call_method(p,:rect,x+10z,sy,w-20z,1z,border);sy+=6z
    heading(p,Val(:settingsScene),Val(:Scene),128269.0,false,flag(4),x,sy,w,z,ink);sy+=23z
    if flag(4)
        call_method(p,:round,x+29z,sy+2z,14z,14z,3z,control);flag(13) && call_method(p,:check,x+29z,sy+2z,14z,ink)
        gap=P.number_at(Int32(240));isfinite(gap) || (gap=6.0)
        call_method(p,:text,Val(Symbol("Scroll to zoom")),x+(43+gap)*z,sy+14z,12z,ink,180z)
        item=hit(p,Val(:scrollZoom),Val(:checkbox),Val(Symbol("Scroll to zoom")),x+25z,sy,180z,20z)
        zoom_flag=number(flag(13) ? 1.0 : 0.0);setprop(item,Val(:checked),zoom_flag);release(zoom_flag);release(item);sy+=24z
        call_method(p,:text,Val(Symbol("Drag or scroll to pan the scene.")),x+29z,sy+12z,12z,muted,w-40z);sy+=22z
        button(p,Val(Symbol("reset-view")),Val(Symbol("Reset view")),x+29z,sy,90z,z,control,ink);sy+=28z
    end
    call_method(p,:rect,x+10z,sy,w-20z,1z,border);sy+=6z
    heading(p,Val(:settingsRenderer),Val(:Renderer),128421.0,true,flag(5),x,sy,w,z,ink);sy+=23z
    if flag(5)
        cell=max(0.0,(w-58z)/3.0)
        renderer(p,Val(Symbol("settings-renderer-canvas")),Val(Symbol("Canvas 2D")),keyeq(state,:renderer,Val(:canvas)),x+29z,sy,cell,z,ink,control,selection)
        renderer(p,Val(Symbol("settings-renderer-webgl2")),Val(:WebGL2),keyeq(state,:renderer,Val(:webgl2)),x+29z+cell,sy,cell,z,ink,control,selection)
        renderer(p,Val(Symbol("settings-renderer-webgpu")),Val(:WebGPU),keyeq(state,:renderer,Val(:webgpu)),x+29z+2cell,sy,cell,z,ink,control,selection)
        sy+=21z;TY.text(p,TY.SMALL,Val(Symbol("Managed by your browser")),x+29z,sy+12z,12z,muted,w-40z)
    end
    if maxscroll>0.0
        body=max(0.0,h-title-2z);thumb=min(body,max(24z,body*body/(total*z)))
        travel=max(0.0,body-thumb);top=y+title+travel*scroll/maxscroll
        call_method(p,:round,x+w-9z,top,6z,thumb,3z,border)
        item=hit(p,Val(:settings_thumb),Val(:button),Val(Symbol("Drag scrollbar")),x+w-12z,top,10z,thumb);release(item)
    end
    release(colors);return Int32(1)
end
@inline function classify(hit::Int32)::Int32
    if !keyeq(hit,:win,Val(:settings))
        keyeq(hit,:key,Val(Symbol("diagnostic-grid-down"))) && return Int32(30)
        keyeq(hit,:key,Val(Symbol("diagnostic-grid-up"))) && return Int32(31)
        keyeq(hit,:key,Val(Symbol("diagnostic-spacing-down"))) && return Int32(32)
        keyeq(hit,:key,Val(Symbol("diagnostic-spacing-up"))) && return Int32(33)
        keyeq(hit,:key,Val(Symbol("diagnostic-manual-x-down"))) && return Int32(34)
        keyeq(hit,:key,Val(Symbol("diagnostic-manual-x-up"))) && return Int32(35)
        keyeq(hit,:key,Val(Symbol("diagnostic-manual-y-down"))) && return Int32(36)
        keyeq(hit,:key,Val(Symbol("diagnostic-manual-y-up"))) && return Int32(37)
        keyeq(hit,:key,Val(Symbol("diagnostic-svg-zoom-down"))) && return Int32(38)
        keyeq(hit,:key,Val(Symbol("diagnostic-svg-zoom-up"))) && return Int32(39)
        keyeq(hit,:key,Val(Symbol("diagnostic-tess-down"))) && return Int32(40)
        keyeq(hit,:key,Val(Symbol("diagnostic-tess-up"))) && return Int32(41)
        keyeq(hit,:key,Val(Symbol("diagnostic-clipboard-copy"))) && return Int32(42)
        keyeq(hit,:key,Val(Symbol("diagnostic-clear"))) && return Int32(43)
        return Int32(0)
    end
    keyeq(hit,:key,Val(:font)) && return Int32(1)
    keyeq(hit,:key,Val(:options)) && return Int32(2)
    keyeq(hit,:key,Val(:style)) && return Int32(3)
    keyeq(hit,:key,Val(:settingsScene)) && return Int32(4)
    keyeq(hit,:key,Val(:settingsRenderer)) && return Int32(5)
    keyeq(hit,:key,Val(Symbol("reset-text-scale"))) && return Int32(6)
    keyeq(hit,:key,Val(Symbol("reset-alignment"))) && return Int32(7)
    keyeq(hit,:key,Val(Symbol("theme-system"))) && return Int32(8)
    keyeq(hit,:key,Val(Symbol("theme-dark"))) && return Int32(9)
    keyeq(hit,:key,Val(Symbol("theme-light"))) && return Int32(10)
    keyeq(hit,:key,Val(Symbol("text-scale"))) && return Int32(11)
    keyeq(hit,:key,Val(Symbol("text-align-left"))) && return Int32(12)
    keyeq(hit,:key,Val(Symbol("text-align-center"))) && return Int32(13)
    keyeq(hit,:key,Val(Symbol("text-align-right"))) && return Int32(14)
    keyeq(hit,:key,Val(:scrollZoom)) && return Int32(15)
    keyeq(hit,:key,Val(Symbol("reset-view"))) && return Int32(16)
    keyeq(hit,:key,Val(Symbol("settings-renderer-canvas"))) && return Int32(17)
    keyeq(hit,:key,Val(Symbol("settings-renderer-webgl2"))) && return Int32(18)
    keyeq(hit,:key,Val(Symbol("settings-renderer-webgpu"))) && return Int32(19)
    keyeq(hit,:key,Val(Symbol("settings-scroll"))) && return Int32(20)
    keyeq(hit,:key,Val(:settings_thumb)) && return Int32(21)
    keyeq(hit,:key,Val(:settings_gallery)) && return Int32(228)
    scrollid=scroll_action(hit);scrollid!=0 && return scrollid
    hover=H.classify(hit);hover!=0 && return hover
    extra=SE.classify(hit);extra!=0 && return extra
    typography=TY.classify(hit);return typography!=0 ? typography : SS.classify(hit)
end
function clipboardResult(invalidate::Int32,value::Int32)::Int32
    message=str(Val(Symbol("Copied to clipboard.")));@inline P.writeProperty(P.diagnostic_id(Int32(7)),message);release(message)
    N.notify(invalidate);return keep(value)
end
function clipboardError(invalidate::Int32,error::Int32)::Int32
    message=str(Val(Symbol("Copy failed.")));@inline P.writeProperty(P.diagnostic_id(Int32(7)),message);release(message)
    N.notify(invalidate);return keep(error)
end
@inline function copy_clipboard!(invalidate::Int32)
    navigator=global_handle(Val(:navigator));clipboard=handle(navigator,Val(:clipboard));release(navigator)
    if clipboard==Int32(2) || clipboard==Int32(4)
        message=str(Val(Symbol("Clipboard API unavailable in this context.")));@inline P.writeProperty(P.diagnostic_id(Int32(7)),message);release(message)
    else
        value=@inline P.readProperty(P.diagnostic_id(Int32(10)));promise=call_handle(clipboard,Val(:writeText),value);release(value)
        fn=module_handle(Val(:clipboardResult));undefined=global_handle(Val(:undefined));ok=call_handle(fn,Val(:bind),undefined,invalidate);release(fn)
        chain=call_handle(promise,Val(:then),ok);release(ok);release(promise)
        fn=module_handle(Val(:clipboardError));bad=call_handle(fn,Val(:bind),undefined,invalidate);release(fn);release(undefined)
        release(call_handle(chain,Val(:catch),bad));release(bad);release(chain)
    end
    release(clipboard);return nothing
end
@inline function activate(id::Int32,state::Int32,manager::Int32,host::Int32,w::Float64,h::Float64,invalidate::Int32)::Int32
    if 234<=id<=239
        return H.activate(id)
    elseif id==228
        return P.set_bool!(Int32(172),!P.bool_at(Int32(172)))
    elseif 1<=id<=5
        slot=P.settings_id(id);P.set_bool!(slot,!P.bool_at(slot))
    elseif id==6
        P.set_number!(P.settings_id(Int32(6)),scalar(10))
    elseif id==7
        value=@inline P.readProperty(P.settings_id(Int32(12)));@inline P.writeProperty(P.settings_id(Int32(11)),value);release(value)
    elseif 8<=id<=10
        return @inline N.activate(N.THEME,id-Int32(7),state,manager,host,w,h,invalidate)
    elseif 12<=id<=14
        id==12 ? N.text!(P.settings_id(Int32(11)),Val(:Left)) : id==13 ? N.text!(P.settings_id(Int32(11)),Val(:Center)) : N.text!(P.settings_id(Int32(11)),Val(:Right))
    elseif id==15
        slot=P.settings_id(Int32(13));P.set_bool!(slot,!P.bool_at(slot))
    elseif id==16
        P.set_number!(P.settings_id(Int32(14)),.70);P.set_number!(P.settings_id(Int32(15)),0.0);P.set_number!(P.settings_id(Int32(16)),0.0)
    elseif 17<=id<=19
        return @inline N.activate(N.RENDERER,id-Int32(16),state,manager,host,w,h,invalidate)
    elseif 124<=id<=130 || 182<=id<=189 || 200<=id<=226
        return SE.activate(id)
    elseif 229<=id<=233 || 150<=id<=166
        return TY.activate(id)
    elseif 175<=id<=181
        return change_scroll!(id)
    elseif 60<=id<=199
        return SS.activate(id)
    elseif 30<=id<=41
        field=(id-Int32(30))÷Int32(2)+Int32(1);slot=P.diagnostic_id(field)
        step=field==2 ? 2.0 : field==3 || field==4 ? 10.0 : 1.0
        upper=field==1 ? 6.0 : field==2 ? 40.0 : field==3 || field==4 ? 300.0 : field==5 ? 4.0 : 12.0
        lower=field==1 || field==5 || field==6 ? 1.0 : 0.0
        P.set_number!(slot,clamp(P.number_at(slot)+(isodd(id) ? step : -step),lower,upper))
    elseif id==42
        copy_clipboard!(invalidate)
    elseif id==43
        diagnostic=handle(state,Val(:diagnostic));array=global_handle(Val(:Array));empty=BrowserWire.invoke(array)
        setprop(diagnostic,Val(:events),empty);release(empty);release(array);release(diagnostic)
    else
        return Int32(0)
    end
    return Int32(1)
end
@inline function slider!(x::Float64,left::Float64,width::Float64)::Int32
    lo=scalar(7);hi=scalar(8);step=scalar(9)
    isfinite(x) && isfinite(left) && isfinite(width) && width>0 && hi>lo && step>0 || return Int32(0)
    value=lo+floor(clamp((x-left)/width,0.0,1.0)*(hi-lo)/step+0.5)*step
    P.set_number!(P.settings_id(Int32(6)),clamp(value,lo,hi))
end
@inline function slider_key!(key::Int32)::Int32
    lo=scalar(7);hi=scalar(8);step=scalar(9);old=scalar(6)
    value=key==36 ? lo : key==35 ? hi : key==37 || key==40 ? old-step : key==38 || key==39 ? old+step : NaN
    isfinite(value) || return Int32(0)
    P.set_number!(P.settings_id(Int32(6)),clamp(value,lo,hi))
end
@inline function wheel!(delta::Float64)::Int32
    stop_scroll!()
    current=scalar(17);limit=scalar(18);isfinite(delta) && isfinite(current) && isfinite(limit) || return Int32(0)
    value=clamp(current+delta,0.0,max(0.0,limit));value==current && return Int32(0)
    P.set_number!(P.settings_id(Int32(17)),value)
end
end
