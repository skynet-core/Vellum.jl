"""Measured, wrapping desktop toolbar shared by painting and desktop layout."""
module PortableToolbar
using ..BrowserWire
include("portable_toolbar_geometry.jl")

const LABELS = (Val(Symbol("💻")),Val(Symbol("🌙")),Val(Symbol("☀️")),Val(Symbol("💻 Backend")),Val(Symbol("✨ Demos")),Val(Symbol("⬇️ HTTP")),Val(Symbol("🕑 Fractal Clock")),Val(Symbol("🔺 3D painting")),Val(Symbol("🎨 Rendering test")))
const COMPACT_LABELS = (LABELS[1],LABELS[2],LABELS[3],LABELS[4],LABELS[5],Val(:HTTP),Val(:Clock),Val(Symbol("3D")),Val(:Render))
const KEYS = (Val(Symbol("theme-system")),Val(Symbol("theme-dark")),Val(Symbol("theme-light")),Val(:backend),Val(Symbol("app-demos")),Val(Symbol("app-http")),Val(Symbol("app-clock")),Val(Symbol("app-paint3d")),Val(Symbol("app-rendering")))
const VALUES = (Val(:system),Val(:dark),Val(:light),Val(Symbol("")),Val(:demos),Val(:http),Val(:clock),Val(:paint3d),Val(:rendering))
const ACCESSIBLE = (Val(Symbol("Theme: system")),Val(Symbol("Theme: dark")),Val(Symbol("Theme: light")),Val(Symbol("Toggle backend panel")),Val(:Demos),LABELS[6],LABELS[7],LABELS[8],LABELS[9])
const COMPACT_ACCESSIBLE = (ACCESSIBLE[1],ACCESSIBLE[2],ACCESSIBLE[3],ACCESSIBLE[4],ACCESSIBLE[5],COMPACT_LABELS[6],COMPACT_LABELS[7],COMPACT_LABELS[8],COMPACT_LABELS[9])
@inline label(i::Int32,narrow::Bool) = narrow ? COMPACT_LABELS[i] : LABELS[i]
@inline key(i::Int32,narrow::Bool) = narrow && i==5 ? Val(:picker) : KEYS[i]
@inline accessible(i::Int32,narrow::Bool) = narrow ? COMPACT_ACCESSIBLE[i] : ACCESSIBLE[i]
@inline value(i::Int32) = VALUES[i]
@inline function active(state::Int32,i::Int32)
    i<=3 ? keyeq(state,:theme,value(i)) : i==4 ? num(state,:backend)!=0.0 : keyeq(state,:app,value(i))
end
@inline function font!(ctx::Int32,size::Float64)
    n=number(size);digits=call_handle(n,Val(:toString));suffix=str(Val(Symbol("px VellumView, VellumIcons, system-ui, sans-serif, \"Apple Color Emoji\", \"Segoe UI Emoji\", \"Noto Color Emoji\"")))
    font=call_handle(digits,Val(:concat),suffix);setprop(ctx,Val(:font),font)
    release(font);release(suffix);release(digits);release(n);nothing
end
@inline function width(ctx::Int32,v::Val)
    t=str(v);m=call_handle(ctx,Val(:measureText),t);w=num(m,:width);right=num(m,:actualBoundingBoxRight);release(m);release(t)
    isfinite(w) && w>=0 || (w=0.0)
    isfinite(right) && right>w && (w=right)
    w+2.0
end
@inline function hit!(p::Int32,i::Int32,narrow::Bool,x::Float64,y::Float64,w::Float64,h::Float64)
    k=str(key(i,narrow));kind=str(i<=3 ? Val(:button) : i==4 ? Val(:backend) : Val(:apptab));v=str(value(i));l=str(accessible(i,narrow))
    a=number(x);b=number(y);c=number(w);d=number(h)
    r=call_handle(p,Val(:hit),k,kind,v,l,a,b,c,d)
    release(r);release(k);release(kind);release(v);release(l);release(a);release(b);release(c);release(d);nothing
end
@inline function text!(p::Int32,v::Val,x::Float64,y::Float64,px::Float64,ink::Float64,w::Float64)
    t=str(v);a=number(x);b=number(y);c=number(px);d=number(ink);e=number(w)
    release(call_handle(p,Val(:text),t,a,b,c,d,e));release(t);release(a);release(b);release(c);release(d);release(e);nothing
end
@inline item_width(view::Float64,scale::Float64,text::Float64)=min(max(1.0,view-8.0*scale),text+12.0*scale)
@inline text_fit(item::Float64,scale::Float64,text::Float64)=text>0.0 ? min(1.0,max(0.0,item-8.0*scale)/text) : 1.0
@inline function toolbarHeight(state::Int32,w::Float64,s::Float64)::Float64
    narrow=w<840.0
    factor=num(state,:fontScale)/100.0
    (!isfinite(factor) || factor<=0.0) && (factor=1.0)
    ctx=handle(state,Val(:measure))
    (ctx==Int32(2) || ctx==Int32(4)) && (release(ctx); return 28.0*s)
    proportional=num(state,:settingsProportionalScale)
    (!isfinite(proportional) || proportional<=0.0) && (proportional=1.0)
    offset=num(state,:settingsProportionalOffset);isfinite(offset) || (offset=0.0)
    points=num(state,:settingsProportionalOffsetPoints);isfinite(points) || (points=0.0)
    size=13.0*s*factor*proportional
    # Emoji in these labels are ordinary fallback glyphs, not the private-use
    # icon codepoints adjusted by font_metrics!.
    row=toolbar_row(s,13.0*s*factor,proportional,offset,points)
    cache=Ptr{Float64}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_toolbar_metrics),Int32))))
    canvas=handle(ctx,Val(:canvas));doc=handle(canvas,Val(:ownerDocument));fonts=handle(doc,Val(:fonts))
    loaded=fonts!=Int32(2) && fonts!=Int32(4) && keyeq(fonts,:status,Val(:loaded))
    release(fonts);release(doc);release(canvas)
    font!(ctx,size)
    # A loaded face can be replaced between frames; a representative sample
    # invalidates the cache even when FontFaceSet.status is already loaded.
    sample=width(ctx,Val(Symbol("💻🌙☀️✨⬇️🕑🔺🎨 Backend Demos HTTP Fractal Clock 3D painting Rendering test")))
    fresh=!loaded || unsafe_load(cache,1)!=size || unsafe_load(cache,2)!=(narrow ? 1.0 : 2.0) || unsafe_load(cache,12)!=sample
    if fresh
        unsafe_store!(cache,loaded ? size : 0.0,1);unsafe_store!(cache,narrow ? 1.0 : 2.0,2);unsafe_store!(cache,sample,12)
    end
    x=4.0*s;y=0.0;gap=2.0*s
    unsafe_store!(cache,row,14);unsafe_store!(cache,s,15)
    Base.Cartesian.@nexprs 9 j -> begin
        i=Int32(j)
        if !(narrow && i==4)
        v=label(i,narrow)
        if fresh
            tw=width(ctx,v);unsafe_store!(cache,tw,Int(i)+2)
        else
            tw=unsafe_load(cache,Int(i)+2)
        end
        item=item_width(w,s,tw)
        if x>4.0*s && x+item>w-4.0*s
            x=4.0*s;y+=row
        end
        fit=text_fit(item,s,tw)
        base=16+5*(Int(i)-1)
        unsafe_store!(cache,x,base);unsafe_store!(cache,y,base+1);unsafe_store!(cache,item,base+2)
        unsafe_store!(cache,toolbar_baseline(y,row,size,fit),base+3)
        unsafe_store!(cache,13.0*s*fit,base+4)
        x+=item+gap
        end
    end
    release(ctx)
    height=y+row;unsafe_store!(cache,height,13)
    return height
end
function paintToolbar(p::Int32,state::Int32,w::Float64)::Int32
    cache=Ptr{Float64}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_toolbar_metrics),Int32))))
    h=unsafe_load(cache,13);row=unsafe_load(cache,14);scale=unsafe_load(cache,15)
    h>0.0 && row>0.0 || return Int32(0)
    narrow=w<840.0
    colors=handle(p,Val(:c));panel=num(colors,:panel);border=num(colors,:border)
    ink=num(colors,:text);selection=num(colors,:selection);control=num(colors,:control)
    call_method(p,:rect,0.0,0.0,w,h,panel);call_method(p,:rect,0.0,h-1.0,w,1.0,border)
    Base.Cartesian.@nexprs 9 j -> begin
        i=Int32(j)
        if !(narrow && i==4)
            base=16+5*(Int(i)-1)
            x=unsafe_load(cache,base);y=unsafe_load(cache,base+1);item=unsafe_load(cache,base+2)
            baseline=unsafe_load(cache,base+3);px=unsafe_load(cache,base+4)
            selected=active(state,i)
            if selected || i==4
                call_method(p,:round,x,y+3.0*scale,item,max(1.0,row-6.0*scale),4.0*scale,selected ? selection : control)
            end
            text!(p,label(i,narrow),x+4.0*scale,baseline,px,ink,max(0.0,item-8.0*scale))
            hit!(p,i,narrow,x,y,item,row)
        end
    end
    release(colors);return Int32(1)
end
end
