"""Semantic typography for portable Settings and Gallery choice paints.

Each role stores a size in pixels and a family independently. Family 0 uses the
role default, 1 the proportional face, and 2 the bundled monospace face.
Overrides apply to semantic paints and to legacy operations marked as code.
"""
module PortableSettingsTypography
using ..BrowserWire
using ..PortableProperties
using ..PortableSettingsStyle
const P=PortableProperties
const SMALL=Int32(0);const BODY=Int32(1);const MONO=Int32(2);const BUTTON=Int32(3);const HEADING=Int32(4)
# Slots 215–217: global font ID, text style and vertical alignment overrides.
@inline default_size(role::Int32)=role==0 ? 9.0 : role==4 ? 18.0 : 13.0
@inline function effective_role(role::Int32)::Int32
    v=P.number_at(Int32(216))
    return isfinite(v) && 1.0<=v<=5.0 ? Base.unsafe_trunc(Int32,v)-Int32(1) : role
end
@inline function size(role::Int32,base::Float64)
    selected=effective_role(role)
    return base*P.number_at(Int32(161)+selected)/(role==SMALL || role==BUTTON ? 12.0 : 13.0)
end
@inline function mono(role::Int32)::Bool
    override=P.number_at(Int32(215));selected=effective_role(role)
    family=override==1.0 || override==2.0 ? override : P.number_at(Int32(166)+selected)
    return family==2.0 || (family==0.0 && selected==MONO)
end
# Baselines are bottom anchored by default; top/center preserve the corresponding
# anchor when a role changes the original font size.
@inline function baseline(role::Int32,y::Float64,px::Float64)
    align=P.number_at(Int32(217));(align==1.0 || align==2.0) || return y
    nominal=role==SMALL || role==BUTTON ? 12.0 : 13.0
    z=px/nominal; baseline0=(role==SMALL || role==BUTTON ? 15.0 : 16.0)*z
    target=align==1.0 ? size(role,px) : align==2.0 ? (20z+size(role,px))/2.0 : baseline0
    return y+target-baseline0
end
@inline function text(p::Int32,role::Int32,label::Val,x::Float64,y::Float64,px::Float64,ink::Float64,w::Float64)
    if mono(role)
        call_method(p,:code,label,x,baseline(role,y,px),size(role,px),ink,w)
    else
        call_method(p,:text,label,x,baseline(role,y,px),size(role,px),ink,w)
    end
    return nothing
end
@inline code_changed()=size(MONO,13.0)!=13.0 || !mono(MONO) || P.number_at(Int32(217))!=0.0
@inline height()=144.0+(P.bool_at(Int32(160)) ? 264.0 : 0.0)
@inline function role_rows(p,role::Int32,label::Val,key::Val,downkey::Val,familykey::Val,x,y,w,z,ink,control)
    call_method(p,:text,label,x+10z,y+15z,12z,ink,(w-10z)*0.55)
    left=x+10z+(w-10z)*0.56; width=(w-10z)*0.44
    call_method(p,:round,left,y+z,width,20z,4z,control)
    v=number(P.number_at(Int32(161)+role));digits=call_handle(v,Val(:toString))
    xx=number(left+5z);yy=number(y+15z);px=number(12z);color=number(ink);limit=number(width-10z)
    release(call_handle(p,Val(:text),digits,xx,yy,px,color,limit))
    release(limit);release(color);release(px);release(yy);release(xx);release(digits);release(v)
    call_method(p,:text,Val(Symbol("−")),left+width-40z,y+15z,12z,ink,16z)
    call_method(p,:text,Val(Symbol("+")),left+width-18z,y+15z,12z,ink,16z)
    PortableSettingsStyle.hit(p,downkey,label,left+width-42z,y,20z,22z)
    PortableSettingsStyle.hit(p,key,label,left+width-21z,y,21z,22z);y+=24z
    family=P.number_at(Int32(166)+role)
    if family==0
        y=PortableSettingsStyle.row(p,familykey,Val(Symbol("  Family")),Val(:Default),x+10z,y,w-10z,z,ink,control)
    elseif family==1
        y=PortableSettingsStyle.row(p,familykey,Val(Symbol("  Family")),Val(:Proportional),x+10z,y,w-10z,z,ink,control)
    else
        y=PortableSettingsStyle.row(p,familykey,Val(Symbol("  Family")),Val(:Monospace),x+10z,y,w-10z,z,ink,control)
    end
    return y
end
@inline function overrides(p,x,y,w,z,ink,control)
    font=P.number_at(Int32(215))
    if font==1
        y=PortableSettingsStyle.row(p,Val(:override_font),Val(Symbol("Override font ID")),Val(:Proportional),x,y,w,z,ink,control)
    elseif font==2
        y=PortableSettingsStyle.row(p,Val(:override_font),Val(Symbol("Override font ID")),Val(:Monospace),x,y,w,z,ink,control)
    else
        y=PortableSettingsStyle.row(p,Val(:override_font),Val(Symbol("Override font ID")),Val(:None),x,y,w,z,ink,control)
    end
    style=P.number_at(Int32(216))
    if style==1
        y=PortableSettingsStyle.row(p,Val(:override_style),Val(Symbol("Override text style")),Val(:Small),x,y,w,z,ink,control)
    elseif style==2
        y=PortableSettingsStyle.row(p,Val(:override_style),Val(Symbol("Override text style")),Val(:Body),x,y,w,z,ink,control)
    elseif style==3
        y=PortableSettingsStyle.row(p,Val(:override_style),Val(Symbol("Override text style")),Val(:Monospace),x,y,w,z,ink,control)
    elseif style==4
        y=PortableSettingsStyle.row(p,Val(:override_style),Val(Symbol("Override text style")),Val(:Button),x,y,w,z,ink,control)
    elseif style==5
        y=PortableSettingsStyle.row(p,Val(:override_style),Val(Symbol("Override text style")),Val(:Heading),x,y,w,z,ink,control)
    else
        y=PortableSettingsStyle.row(p,Val(:override_style),Val(Symbol("Override text style")),Val(:None),x,y,w,z,ink,control)
    end
    align=P.number_at(Int32(217))
    if align==1
        y=PortableSettingsStyle.row(p,Val(:override_align),Val(Symbol("Text vertical alignment")),Val(:Top),x,y,w,z,ink,control)
    elseif align==2
        y=PortableSettingsStyle.row(p,Val(:override_align),Val(Symbol("Text vertical alignment")),Val(:Center),x,y,w,z,ink,control)
    elseif align==3
        y=PortableSettingsStyle.row(p,Val(:override_align),Val(Symbol("Text vertical alignment")),Val(:Bottom),x,y,w,z,ink,control)
    else
        y=PortableSettingsStyle.row(p,Val(:override_align),Val(Symbol("Text vertical alignment")),Val(:Default),x,y,w,z,ink,control)
    end
    drag=P.number_at(Int32(241))
    if drag==0; y=PortableSettingsStyle.row(p,Val(:drag_text_style),Val(Symbol("DragValue text style")),Val(:Button),x,y,w,z,ink,control)
    elseif drag==1; y=PortableSettingsStyle.row(p,Val(:drag_text_style),Val(Symbol("DragValue text style")),Val(:Small),x,y,w,z,ink,control)
    elseif drag==2; y=PortableSettingsStyle.row(p,Val(:drag_text_style),Val(Symbol("DragValue text style")),Val(:Body),x,y,w,z,ink,control)
    elseif drag==3; y=PortableSettingsStyle.row(p,Val(:drag_text_style),Val(Symbol("DragValue text style")),Val(:Monospace),x,y,w,z,ink,control)
    else; y=PortableSettingsStyle.row(p,Val(:drag_text_style),Val(Symbol("DragValue text style")),Val(:Heading),x,y,w,z,ink,control);end
    wrap=P.number_at(Int32(242))
    if wrap==1; return PortableSettingsStyle.row(p,Val(:text_wrap_mode),Val(Symbol("Text Wrap Mode")),Val(:Extend),x,y,w,z,ink,control)
    elseif wrap==2; return PortableSettingsStyle.row(p,Val(:text_wrap_mode),Val(Symbol("Text Wrap Mode")),Val(:Wrap),x,y,w,z,ink,control)
    elseif wrap==3; return PortableSettingsStyle.row(p,Val(:text_wrap_mode),Val(Symbol("Text Wrap Mode")),Val(:Truncate),x,y,w,z,ink,control)
    else; return PortableSettingsStyle.row(p,Val(:text_wrap_mode),Val(Symbol("Text Wrap Mode")),Val(:None),x,y,w,z,ink,control);end
end
@inline function draw(p,x,y,w,z,ink,control)
    # Reuse the standard row widgets so their hit bounds and keyboard focus agree.
    y=PortableSettingsStyle.group(p,Val(Symbol("style-text-styles")),Val(Symbol("Text styles")),Val(Symbol("🔠")),P.bool_at(Int32(160)),x,y,w,z,ink)
    P.bool_at(Int32(160)) || return y
    y=role_rows(p,Int32(0),Val(:Small),Val(Symbol("text-size-small")),Val(Symbol("text-down-small")),Val(Symbol("text-family-small")),x,y,w,z,ink,control)
    y=role_rows(p,Int32(1),Val(:Body),Val(Symbol("text-size-body")),Val(Symbol("text-down-body")),Val(Symbol("text-family-body")),x,y,w,z,ink,control)
    y=role_rows(p,Int32(2),Val(:Monospace),Val(Symbol("text-size-mono")),Val(Symbol("text-down-mono")),Val(Symbol("text-family-mono")),x,y,w,z,ink,control)
    y=role_rows(p,Int32(3),Val(:Button),Val(Symbol("text-size-button")),Val(Symbol("text-down-button")),Val(Symbol("text-family-button")),x,y,w,z,ink,control)
    y=role_rows(p,Int32(4),Val(:Heading),Val(Symbol("text-size-heading")),Val(Symbol("text-down-heading")),Val(Symbol("text-family-heading")),x,y,w,z,ink,control)
    y=PortableSettingsStyle.row(p,Val(Symbol("text-reset")),Val(Symbol("Reset text styles")),Val(:Reset),x+10z,y,w-10z,z,ink,control)
    return y
end
@inline function classify(h::Int32)::Int32
    keyeq(h,:key,Val(:drag_text_style)) && return Int32(232)
    keyeq(h,:key,Val(:text_wrap_mode)) && return Int32(233)
    keyeq(h,:key,Val(:override_font)) && return Int32(229)
    keyeq(h,:key,Val(:override_style)) && return Int32(230)
    keyeq(h,:key,Val(:override_align)) && return Int32(231)
    keyeq(h,:key,Val(Symbol("style-text-styles"))) && return Int32(150)
    keyeq(h,:key,Val(Symbol("text-size-small"))) && return Int32(151)
    keyeq(h,:key,Val(Symbol("text-size-body"))) && return Int32(152)
    keyeq(h,:key,Val(Symbol("text-size-mono"))) && return Int32(153)
    keyeq(h,:key,Val(Symbol("text-size-button"))) && return Int32(154)
    keyeq(h,:key,Val(Symbol("text-size-heading"))) && return Int32(155)
    keyeq(h,:key,Val(Symbol("text-family-small"))) && return Int32(156)
    keyeq(h,:key,Val(Symbol("text-family-body"))) && return Int32(157)
    keyeq(h,:key,Val(Symbol("text-family-mono"))) && return Int32(158)
    keyeq(h,:key,Val(Symbol("text-family-button"))) && return Int32(159)
    keyeq(h,:key,Val(Symbol("text-family-heading"))) && return Int32(160)
    keyeq(h,:key,Val(Symbol("text-down-small"))) && return Int32(162)
    keyeq(h,:key,Val(Symbol("text-down-body"))) && return Int32(163)
    keyeq(h,:key,Val(Symbol("text-down-mono"))) && return Int32(164)
    keyeq(h,:key,Val(Symbol("text-down-button"))) && return Int32(165)
    keyeq(h,:key,Val(Symbol("text-down-heading"))) && return Int32(166)
    keyeq(h,:key,Val(Symbol("text-reset"))) && return Int32(161)
    return Int32(0)
end
@inline function activate(id::Int32)::Int32
    if id==232 || id==233
        slot=id==232 ? Int32(241) : Int32(242);limit=id==232 ? 4.0 : 3.0
        v=P.number_at(slot);P.set_number!(slot,!isfinite(v) || v>=limit ? 0.0 : v+1.0)
    elseif 229<=id<=231
        slot=Int32(215)+id-Int32(229);limit=id==229 ? 2.0 : id==230 ? 5.0 : 3.0
        v=P.number_at(slot);P.set_number!(slot,!isfinite(v) || v>=limit ? 0.0 : v+1.0)
    elseif id==150
        P.set_bool!(Int32(160),!P.bool_at(Int32(160)))
    elseif 151<=id<=155
        slot=Int32(161)+id-Int32(151);v=P.number_at(slot)
        P.set_number!(slot,min(30.0,v+1.0))
    elseif 156<=id<=160
        slot=Int32(166)+id-Int32(156);v=P.number_at(slot)
        P.set_number!(slot,v>=2.0 ? 0.0 : v+1.0)
    elseif 162<=id<=166
        slot=Int32(161)+id-Int32(162);P.set_number!(slot,max(8.0,P.number_at(slot)-1.0))
    elseif id==161
        for role in Int32(0):Int32(4)
            P.set_number!(Int32(161)+role,default_size(role));P.set_number!(Int32(166)+role,0.0)
        end
    else
        return Int32(0)
    end
    return Int32(1)
end
end
