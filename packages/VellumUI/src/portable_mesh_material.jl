"""Resolve materials for Julia-produced mesh commands at scene submission."""
module PortableMeshMaterial
using ..BrowserWire
import ..PortableGroups
import ..PortablePickerPaint

@inline function channel!(tint::Int32,i::Int32,value::Float64)
    h=number(value)
    setindex_handle(tint,i,h)
    release(h)
end

"""Submit one runtime mesh through the same surface visitor on every renderer."""
function presentMesh(emit::Int32,item::Int32,unit::Int32)::Int32
    mesh=handle(item,Val(:mesh))
    if (@inline PortablePickerPaint.submit!(emit,mesh))
        release(mesh)
        return Int32(2)
    end
    if (@inline PortableGroups.emit_marker(emit,item,mesh,unit))!=0
        release(mesh)
        return Int32(2)
    end
    rgbvalue=num(mesh,:vellumRGB)
    if isfinite(rgbvalue)
        rgb=Base.unsafe_trunc(Int32,clamp(rgbvalue,0.0,16777215.0))
        alpha=num(mesh,:vellumAlpha)
        alpha=isfinite(alpha) ? clamp(alpha/255.0,0.0,1.0) : 1.0
        additive=num(mesh,:vellumAdditive)==1.0
        scale=additive ? 1.0/255 : alpha/255
        tint=handle(item,Val(:tint))
        channel!(tint,Int32(0),((rgb>>16)&255)*scale)
        channel!(tint,Int32(1),((rgb>>8)&255)*scale)
        channel!(tint,Int32(2),(rgb&255)*scale)
        channel!(tint,Int32(3),additive ? 0.0 : alpha)
        setprop(item,Val(:additive),additive ? Int32(6) : Int32(8))
        release(tint)
        value=number(Float64(rgb)); radix=number(16.0)
        digits=call_handle(value,Val(:toString),radix)
        width=number(6.0); zero=str(Val(Symbol("0")))
        padded=call_handle(digits,Val(:padStart),width,zero)
        prefix=str(Val(Symbol("#")))
        css=call_handle(prefix,Val(:concat),padded)
        setprop(item,Val(:solid),css)
        release(css); release(prefix); release(padded); release(zero); release(width)
        release(digits); release(radix); release(value)
    end
    release(mesh)
    return BrowserWire.invoke(emit,item)
end
end
