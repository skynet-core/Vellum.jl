"""Style controls and desktop palette overrides for the portable demo."""
module PortableSettingsStyle
using ..BrowserWire
using ..PortableProperties
using ..PortableSettingsCaret
const P=PortableProperties
@inline height()::Float64 = 96.0+(P.bool_at(Int32(93)) ? 336.0+PortableSettingsCaret.height() : 0.0)+(P.bool_at(Int32(94)) ? 72.0 : 0.0)+(P.bool_at(Int32(95)) ? 240.0 : 0.0)
@inline function hit(p::Int32,key::Val,label::Val,x::Float64,y::Float64,w::Float64,h::Float64)
    k=str(key);kind=str(Val(:button));v=str(Val(Symbol("")));l=str(label)
    a=number(x);b=number(y);c=number(w);d=number(h)
    result=call_handle(p,Val(:hit),k,kind,v,l,a,b,c,d)
    release(k);release(kind);release(v);release(l);release(a);release(b);release(c);release(d)
    release(result);nothing
end
@inline function row(p,key,label,value,x,y,w,z,ink,control)
    call_method(p,:text,label,x,y+15z,12z,ink,w*0.55)
    left=x+w*0.56; width=w*0.44
    call_method(p,:round,left,y+z,width,20z,4z,control)
    call_method(p,:text,value,left+5z,y+15z,12z,ink,width-10z)
    hit(p,key,label,left,y,width,22z)
    return y+24z
end
@inline function group(p,key,label,icon,opened,x,y,w,z,ink)
    if opened
        call_method(p,:text,Val(Symbol("▾")),x,y+15z,12z,ink,14z)
    else
        call_method(p,:text,Val(Symbol("▸")),x,y+15z,12z,ink,14z)
    end
    call_method(p,:text,icon,x+16z,y+15z,12z,ink,20z)
    call_method(p,:text,label,x+38z,y+15z,12z,ink,w-38z)
    hit(p,key,label,x,y,w,22z)
    return y+24z
end
# A negative override follows whichever built-in theme is active.
@inline function base_color(index::Int32,dark::Bool)::Float64
    index==0 && return dark ? Float64(0x252525) : Float64(0xf8f8f8)
    index==1 && return dark ? Float64(0x252525) : Float64(0xf8f8f8)
    index==2 && return dark ? Float64(0x454545) : Float64(0xe4e4e4)
    index==3 && return dark ? Float64(0xe5e5e5) : Float64(0x333333)
    index==4 && return dark ? Float64(0x5aaaff) : Float64(0x009bff)
    return dark ? Float64(0x386e92) : Float64(0x8ed1ff)
end
@inline function selected_index()::Int32
    v=P.number_at(Int32(119));return isfinite(v) && 0.0<=v<=5.0 ? Base.unsafe_trunc(Int32,v) : Int32(0)
end
@inline palette_slot(index::Int32,dark::Bool)=index+(dark ? Int32(113) : Int32(228))
@inline current_color_slot()=palette_slot(selected_index(),P.bool_at(Int32(120)))
@inline function resolved_color(index::Int32,dark::Bool)::Float64
    v=P.number_at(palette_slot(index,dark))
    return isfinite(v) && v>=0.0 ? v : base_color(index,dark)
end
@inline color_value(index::Int32)::Float64 = resolved_color(index,P.bool_at(Int32(120)))
@inline function color_row(p,key::Val,label::Val,index::Int32,x,y,w,z,ink,control)
    call_method(p,:text,label,x,y+15z,12z,ink,w-46z)
    left=x+w-42z;call_method(p,:round,left,y+2z,34z,18z,3z,color_value(index))
    index==selected_index() && call_method(p,:text,Val(Symbol("▸")),left-12z,y+15z,12z,ink,12z)
    hit(p,key,label,x,y,w,22z);return y+24z
end
@inline function scalar_text(p,value::Float64,x,y,z,ink,w)
    boxed=number(value);text=call_handle(boxed,Val(:toString));a=number(x);b=number(y);c=number(12z);d=number(ink);e=number(w)
    release(call_handle(p,Val(:text),text,a,b,c,d,e));release(e);release(d);release(c);release(b);release(a);release(text);release(boxed);nothing
end
@inline function adjust_row(p,down::Val,up::Val,label::Val,value::Float64,x,y,w,z,ink,control)
    call_method(p,:text,label,x,y+15z,12z,ink,w-100z);left=x+w-96z
    call_method(p,:round,left,y+z,20z,20z,3z,control);call_method(p,:text,Val(Symbol("−")),left+4z,y+15z,12z,ink,14z)
    hit(p,down,label,left,y,20z,22z);scalar_text(p,value,left+26z,y+15z,z,ink,44z)
    call_method(p,:round,left+74z,y+z,20z,20z,3z,control);call_method(p,:text,Val(Symbol("+")),left+78z,y+15z,12z,ink,14z)
    hit(p,up,label,left+74z,y,20z,22z);return y+24z
end
@inline function channel_row(p,down::Val,up::Val,fastdown::Val,fastup::Val,label::Val,shift::Int32,x,y,w,z,ink,control)
    color=Base.unsafe_trunc(UInt32,color_value(selected_index()))
    value=Float64((color >> shift) & UInt32(255));left=x+w-134z
    call_method(p,:text,label,x,y+15z,12z,ink,max(0.0,w-140z))
    call_method(p,:round,left,y+z,24z,20z,3z,control);call_method(p,:text,Val(Symbol("−16")),left+2z,y+15z,10z,ink,21z);hit(p,fastdown,label,left,y,24z,22z)
    call_method(p,:round,left+26z,y+z,20z,20z,3z,control);call_method(p,:text,Val(Symbol("−")),left+30z,y+15z,12z,ink,14z);hit(p,down,label,left+26z,y,20z,22z)
    scalar_text(p,value,left+50z,y+15z,z,ink,35z)
    call_method(p,:round,left+88z,y+z,20z,20z,3z,control);call_method(p,:text,Val(Symbol("+")),left+92z,y+15z,12z,ink,14z);hit(p,up,label,left+88z,y,20z,22z)
    call_method(p,:round,left+110z,y+z,24z,20z,3z,control);call_method(p,:text,Val(Symbol("+16")),left+112z,y+15z,10z,ink,21z);hit(p,fastup,label,left+110z,y,24z,22z)
    return y+24z
end
@inline function channel_track(p,key::Val,label::Val,shift::Int32,x,y,w,z,ink,control)
    color=Base.unsafe_trunc(UInt32,color_value(selected_index()));value=Float64((color >> shift) & UInt32(255))
    left=x+8z;width=max(20.0,w-16z)
    call_method(p,:round,left,y+9z,width,5z,2z,control)
    call_method(p,:round,left+(width-10z)*value/255.0,y+3z,10z,17z,4z,ink)
    k=str(key);kind=str(Val(:slider));v=str(Val(Symbol("")));l=str(label)
    a=number(left);b=number(y);c=number(width);d=number(22z)
    h=call_handle(p,Val(:hit),k,kind,v,l,a,b,c,d)
    release(h);release(k);release(kind);release(v);release(l);release(a);release(b);release(c);release(d)
    return y+24z
end
@inline function channel_set!(id::Int32,value::Float64)::Int32
    96<=id<=98 && isfinite(value) || return Int32(0)
    shift=Int32(16)-Int32(8)*(id-Int32(96));color=Base.unsafe_trunc(UInt32,color_value(selected_index()))
    next=Base.unsafe_trunc(UInt32,clamp(floor(value+0.5),0.0,255.0));mask=UInt32(255)<<shift
    P.set_number!(current_color_slot(),Float64((color & ~mask) | (next<<shift)))
end
@inline function channel_pointer!(id::Int32,x::Float64,left::Float64,width::Float64)::Int32
    isfinite(x) && isfinite(left) && isfinite(width) && width>0.0 || return Int32(0)
    channel_set!(id,255.0*clamp((x-left)/width,0.0,1.0))
end
@inline function channel_key!(id::Int32,key::Int32)::Int32
    96<=id<=98 || return Int32(0)
    shift=Int32(16)-Int32(8)*(id-Int32(96));color=Base.unsafe_trunc(UInt32,color_value(selected_index()));value=Float64((color>>shift)&UInt32(255))
    next=key==36 ? 0.0 : key==35 ? 255.0 : key==37 || key==40 ? value-1.0 : key==38 || key==39 ? value+1.0 : NaN
    isfinite(next) ? channel_set!(id,next) : Int32(0)
end
@inline saved_color()=P.number_at(current_color_slot())
@inline restore_color!(value::Float64)=P.set_number!(current_color_slot(),value)
@inline function slider_geometry(w::Float64,z::Float64)
    available=max(20.0,w-170z);requested=P.number_at(Int32(238))
    span=isfinite(requested) && requested>0.0 ? min(available,max(20z,requested*z)) : available
    rail=P.number_at(Int32(239));rail=isfinite(rail) ? clamp(rail,1.0,20.0)*z : 5z
    return span,rail
end
@inline function spacing_row(p,x,y,w,z,ink,control)
    return adjust_row(p,Val(:style_spacing_down),Val(:style_spacing_up),Val(Symbol("Choice spacing (px)")),P.number_at(Int32(91)),x,y,w,z,ink,control)
end
@inline function draw(p::Int32,state::Int32,x::Float64,sy::Float64,w::Float64,z::Float64,ink::Float64,control::Float64,selection::Float64)::Float64
    x+=29z;w=max(0.0,w-44z)
    sy=group(p,Val(Symbol("style-spacing")),Val(:Spacing),Val(Symbol("📏")),P.bool_at(Int32(95)),x,sy,w,z,ink)
    if P.bool_at(Int32(95))
        sy=spacing_row(p,x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_padding_down),Val(:style_padding_up),Val(Symbol("Choice padding (px)")),P.number_at(Int32(121)),x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_margin_left_down),Val(:style_margin_left_up),Val(Symbol("Panels margin left")),P.number_at(Int32(234)),x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_margin_right_down),Val(:style_margin_right_up),Val(Symbol("Panels margin right")),P.number_at(Int32(235)),x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_margin_top_down),Val(:style_margin_top_up),Val(Symbol("Panels margin top")),P.number_at(Int32(236)),x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_margin_bottom_down),Val(:style_margin_bottom_up),Val(Symbol("Panels margin bottom")),P.number_at(Int32(237)),x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_slider_width_down),Val(:style_slider_width_up),Val(Symbol("Text scale width (0=auto)")),P.number_at(Int32(238)),x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_slider_rail_down),Val(:style_slider_rail_up),Val(Symbol("Text scale rail height")),P.number_at(Int32(239)),x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_checkbox_gap_down),Val(:style_checkbox_gap_up),Val(Symbol("Settings checkbox gap")),P.number_at(Int32(240)),x+10z,sy,w-10z,z,ink,control)
        sy=row(p,Val(:style_spacing_reset),Val(Symbol("Reset spacing")),Val(:Reset),x+10z,sy,w-10z,z,ink,control)
    end
    sy=group(p,Val(Symbol("style-interaction")),Val(:Interaction),Val(Symbol("☝️")),P.bool_at(Int32(94)),x,sy,w,z,ink)
    if P.bool_at(Int32(94))
        if P.bool_at(Int32(92))
            sy=row(p,Val(Symbol("style-choice-focus")),Val(Symbol("Choice focus outline")),Val(:On),x+10z,sy,w-10z,z,ink,control)
        else
            sy=row(p,Val(Symbol("style-choice-focus")),Val(Symbol("Choice focus outline")),Val(:Off),x+10z,sy,w-10z,z,ink,control)
        end
        corner=P.number_at(Int32(96));side=P.number_at(Int32(97))
        sy=adjust_row(p,Val(:style_corner_down),Val(:style_corner_up),Val(Symbol("Corner resize radius")),corner>0.0 ? corner : 14.0,x+10z,sy,w-10z,z,ink,control)
        sy=adjust_row(p,Val(:style_side_down),Val(:style_side_up),Val(Symbol("Side resize radius")),side>0.0 ? side : 6.0,x+10z,sy,w-10z,z,ink,control)
    end
    sy=group(p,Val(Symbol("style-visuals")),Val(:Visuals),Val(Symbol("🎨")),P.bool_at(Int32(93)),x,sy,w,z,ink)
    if P.bool_at(Int32(93))
        sy=PortableSettingsCaret.draw(p,x+10z,sy,w-10z,z,ink,control)
        sy=color_row(p,Val(:style_window),Val(Symbol("Window background")),Int32(0),x+10z,sy,w-10z,z,ink,control)
        sy=color_row(p,Val(:style_panel),Val(Symbol("Panel background")),Int32(1),x+10z,sy,w-10z,z,ink,control)
        sy=color_row(p,Val(:style_button),Val(Symbol("Button background")),Int32(2),x+10z,sy,w-10z,z,ink,control)
        sy=color_row(p,Val(:style_text),Val(Symbol("Text color")),Int32(3),x+10z,sy,w-10z,z,ink,control)
        sy=color_row(p,Val(:style_link),Val(Symbol("Hyperlink color")),Int32(4),x+10z,sy,w-10z,z,ink,control)
        sy=color_row(p,Val(:style_selection),Val(Symbol("Selection color")),Int32(5),x+10z,sy,w-10z,z,ink,control)
        sy=channel_row(p,Val(:style_red_down),Val(:style_red_up),Val(:style_red_fast_down),Val(:style_red_fast_up),Val(:Red),Int32(16),x+10z,sy,w-10z,z,ink,control)
        sy=channel_track(p,Val(:style_red_track),Val(Symbol("Red channel")),Int32(16),x+10z,sy,w-10z,z,ink,control)
        sy=channel_row(p,Val(:style_green_down),Val(:style_green_up),Val(:style_green_fast_down),Val(:style_green_fast_up),Val(:Green),Int32(8),x+10z,sy,w-10z,z,ink,control)
        sy=channel_track(p,Val(:style_green_track),Val(Symbol("Green channel")),Int32(8),x+10z,sy,w-10z,z,ink,control)
        sy=channel_row(p,Val(:style_blue_down),Val(:style_blue_up),Val(:style_blue_fast_down),Val(:style_blue_fast_up),Val(:Blue),Int32(0),x+10z,sy,w-10z,z,ink,control)
        sy=channel_track(p,Val(:style_blue_track),Val(Symbol("Blue channel")),Int32(0),x+10z,sy,w-10z,z,ink,control)
        sy=row(p,Val(:style_color_reset),Val(Symbol("Selected color")),Val(:Reset),x+10z,sy,w-10z,z,ink,control)
        sy=row(p,Val(:style_visuals_reset),Val(Symbol("Built-in theme")),Val(:Reset),x+10z,sy,w-10z,z,ink,control)
    end
    return sy
end
@inline function classify(hitobj::Int32)::Int32
    keyeq(hitobj,:key,Val(:style_design)) && return Int32(149)
    caret=PortableSettingsCaret.classify(hitobj);caret!=0 && return caret
    keyeq(hitobj,:key,Val(Symbol("style-choice-color"))) && return Int32(60)
    keyeq(hitobj,:key,Val(Symbol("style-choice-spacing"))) && return Int32(61)
    keyeq(hitobj,:key,Val(Symbol("style-choice-focus"))) && return Int32(62)
    keyeq(hitobj,:key,Val(Symbol("style-visuals"))) && return Int32(63)
    keyeq(hitobj,:key,Val(Symbol("style-interaction"))) && return Int32(64)
    keyeq(hitobj,:key,Val(Symbol("style-spacing"))) && return Int32(65)
    keyeq(hitobj,:key,Val(Symbol("style-corner"))) && return Int32(66)
    keyeq(hitobj,:key,Val(Symbol("style-side"))) && return Int32(67)
    keyeq(hitobj,:key,Val(:style_window)) && return Int32(70)
    keyeq(hitobj,:key,Val(:style_panel)) && return Int32(71)
    keyeq(hitobj,:key,Val(:style_button)) && return Int32(72)
    keyeq(hitobj,:key,Val(:style_text)) && return Int32(73)
    keyeq(hitobj,:key,Val(:style_link)) && return Int32(74)
    keyeq(hitobj,:key,Val(:style_selection)) && return Int32(75)
    keyeq(hitobj,:key,Val(:style_visuals_reset)) && return Int32(76)
    keyeq(hitobj,:key,Val(:style_red_down)) && return Int32(77)
    keyeq(hitobj,:key,Val(:style_red_up)) && return Int32(78)
    keyeq(hitobj,:key,Val(:style_green_down)) && return Int32(79)
    keyeq(hitobj,:key,Val(:style_green_up)) && return Int32(80)
    keyeq(hitobj,:key,Val(:style_blue_down)) && return Int32(81)
    keyeq(hitobj,:key,Val(:style_blue_up)) && return Int32(82)
    keyeq(hitobj,:key,Val(:style_color_reset)) && return Int32(83)
    keyeq(hitobj,:key,Val(:style_spacing_down)) && return Int32(84)
    keyeq(hitobj,:key,Val(:style_spacing_up)) && return Int32(85)
    keyeq(hitobj,:key,Val(:style_spacing_reset)) && return Int32(86)
    keyeq(hitobj,:key,Val(:style_padding_down)) && return Int32(87)
    keyeq(hitobj,:key,Val(:style_padding_up)) && return Int32(88)
    keyeq(hitobj,:key,Val(:style_red_fast_down)) && return Int32(90)
    keyeq(hitobj,:key,Val(:style_red_fast_up)) && return Int32(91)
    keyeq(hitobj,:key,Val(:style_green_fast_down)) && return Int32(92)
    keyeq(hitobj,:key,Val(:style_green_fast_up)) && return Int32(93)
    keyeq(hitobj,:key,Val(:style_blue_fast_down)) && return Int32(94)
    keyeq(hitobj,:key,Val(:style_blue_fast_up)) && return Int32(95)
    keyeq(hitobj,:key,Val(:style_red_track)) && return Int32(96)
    keyeq(hitobj,:key,Val(:style_green_track)) && return Int32(97)
    keyeq(hitobj,:key,Val(:style_blue_track)) && return Int32(98)
    keyeq(hitobj,:key,Val(:style_corner_down)) && return Int32(131)
    keyeq(hitobj,:key,Val(:style_corner_up)) && return Int32(132)
    keyeq(hitobj,:key,Val(:style_side_down)) && return Int32(133)
    keyeq(hitobj,:key,Val(:style_side_up)) && return Int32(134)
    keyeq(hitobj,:key,Val(:style_margin_left_down)) && return Int32(135)
    keyeq(hitobj,:key,Val(:style_margin_left_up)) && return Int32(136)
    keyeq(hitobj,:key,Val(:style_margin_right_down)) && return Int32(137)
    keyeq(hitobj,:key,Val(:style_margin_right_up)) && return Int32(138)
    keyeq(hitobj,:key,Val(:style_margin_top_down)) && return Int32(139)
    keyeq(hitobj,:key,Val(:style_margin_top_up)) && return Int32(140)
    keyeq(hitobj,:key,Val(:style_margin_bottom_down)) && return Int32(141)
    keyeq(hitobj,:key,Val(:style_margin_bottom_up)) && return Int32(142)
    keyeq(hitobj,:key,Val(:style_slider_width_down)) && return Int32(143)
    keyeq(hitobj,:key,Val(:style_slider_width_up)) && return Int32(144)
    keyeq(hitobj,:key,Val(:style_slider_rail_down)) && return Int32(145)
    keyeq(hitobj,:key,Val(:style_slider_rail_up)) && return Int32(146)
    keyeq(hitobj,:key,Val(:style_checkbox_gap_down)) && return Int32(147)
    keyeq(hitobj,:key,Val(:style_checkbox_gap_up)) && return Int32(148)
    return Int32(0)
end
@inline function activate(id::Int32)::Int32
    if id==149; P.set_bool!(P.DESIGN_SELECTED,!P.bool_at(P.DESIGN_SELECTED))
    elseif 110<=id<=126;return PortableSettingsCaret.activate(id)
    elseif id==60
        P.set_number!(Int32(90),P.number_at(Int32(90))>=3.0 ? 0.0 : P.number_at(Int32(90))+1.0)
    elseif id==61
        P.set_number!(Int32(91),P.number_at(Int32(91))>0.0 ? 0.0 : 8.0)
    elseif id==62
        P.set_bool!(Int32(92),!P.bool_at(Int32(92)))
    elseif 63<=id<=65
        slot=Int32(93)+id-Int32(63);P.set_bool!(slot,!P.bool_at(slot))
    elseif id==66
        v=P.number_at(Int32(96));P.set_number!(Int32(96),v==0.0 ? 10.0 : v==10.0 ? 22.0 : 0.0)
    elseif id==67
        v=P.number_at(Int32(97));P.set_number!(Int32(97),v==0.0 ? 3.0 : v==3.0 ? 10.0 : 0.0)
    elseif 70<=id<=75
        P.set_number!(Int32(119),Float64(id-Int32(70)))
    elseif id==76
        for i in Int32(0):Int32(5);P.set_number!(palette_slot(i,P.bool_at(Int32(120))),-1.0);end
        P.set_number!(Int32(90),0.0)
    elseif 77<=id<=82 || 90<=id<=95
        fast=id>=90;offset=id-(fast ? Int32(90) : Int32(77));channel=offset÷Int32(2);shift=Int32(16)-Int32(8)*channel
        color=Base.unsafe_trunc(UInt32,color_value(selected_index()))
        prior=Int32((color >> shift) & UInt32(255));next=clamp(prior+(isodd(offset) ? Int32(1) : Int32(-1))*(fast ? Int32(16) : Int32(1)),Int32(0),Int32(255))
        mask=UInt32(255)<<shift;updated=(color & ~mask) | (UInt32(next)<<shift)
        P.set_number!(current_color_slot(),Float64(updated))
    elseif id==83
        P.set_number!(current_color_slot(),-1.0)
    elseif id==84 || id==85
        P.set_number!(Int32(91),clamp(P.number_at(Int32(91))+(id==84 ? -1.0 : 1.0),0.0,40.0))
    elseif id==86
        P.set_number!(Int32(91),0.0);P.set_number!(Int32(121),0.0)
        P.set_number!(Int32(234),10.0);P.set_number!(Int32(235),10.0);P.set_number!(Int32(236),10.0);P.set_number!(Int32(237),0.0)
        P.set_number!(Int32(238),0.0);P.set_number!(Int32(239),5.0);P.set_number!(Int32(240),6.0)
    elseif 131<=id<=148
        field=(id-Int32(131))÷Int32(2);delta=isodd(id) ? -1.0 : 1.0
        slot=field==0 ? Int32(96) : field==1 ? Int32(97) : Int32(234)+field-Int32(2)
        old=P.number_at(slot);old=field==0 && old==0.0 ? 14.0 : field==1 && old==0.0 ? 6.0 : old
        step=field==6 ? 10.0 : 1.0;upper=field==6 ? 400.0 : field==7 ? 20.0 : 100.0;lower=field==0 || field==1 || field==7 ? 1.0 : 0.0
        P.set_number!(slot,clamp(old+delta*step,lower,upper))
    elseif id==87 || id==88
        P.set_number!(Int32(121),clamp(P.number_at(Int32(121))+(id==87 ? -1.0 : 1.0),0.0,40.0))
    else
        return Int32(0)
    end
    return Int32(1)
end

"""Resolve the desktop palette in Julia; each role has its own override."""
@inline function palette_entry!(palette::Int32,key::Val,value::Float64)
    boxed=number(value);setprop(palette,key,boxed);release(boxed);nothing
end
function drawPalette(darkhandle::Int32)::Int32
    dark=darkhandle==Int32(6)
    P.set_bool!(Int32(120),dark)
    ctor=global_handle(Val(:Object));palette=BrowserWire.invoke(ctor);release(ctor)
    palette_entry!(palette,Val(:bg),dark ? Float64(0x1b1b1b) : Float64(0xfafafa))
    palette_entry!(palette,Val(:window),resolved_color(Int32(0),dark))
    palette_entry!(palette,Val(:panel),resolved_color(Int32(1),dark))
    palette_entry!(palette,Val(:control),resolved_color(Int32(2),dark))
    palette_entry!(palette,Val(:text),resolved_color(Int32(3),dark))
    palette_entry!(palette,Val(:link),resolved_color(Int32(4),dark))
    palette_entry!(palette,Val(:selection),resolved_color(Int32(5),dark))
    palette_entry!(palette,Val(:border),dark ? Float64(0x606060) : Float64(0xbdbdbd))
    palette_entry!(palette,Val(:muted),dark ? Float64(0xaaaaaa) : Float64(0x888888))
    palette_entry!(palette,Val(:white),dark ? Float64(0x303030) : Float64(0xffffff))
    palette_entry!(palette,Val(:disabled),dark ? Float64(0x777777) : Float64(0xaaaaaa))
    return palette
end
end
