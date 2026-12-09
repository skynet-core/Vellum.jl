"""Direct Wasm transitions for stock Gallery and nested Scene input."""
module PortableGalleryInput
using ..BrowserWire
using ..PortableProperties
const P=PortableProperties
@inline function button!(which::Int32,field::Int32)::Int32
    id=P.gallery_id(which,field)
    if field==7
        P.set_number!(id,P.number_at(id)+1.0)
    elseif field==4
        P.set_number!(id,P.number_at(id)>=360.0 ? 0.0 : P.number_at(id)+1.0)
    elseif 20<=field<=23
        P.set_number!(P.gallery_id(which,Int32(14)),Float64(field-Int32(20)))
        P.set_bool!(P.gallery_id(which,Int32(15)),false)
    elseif field==2 || field==8 || field==9 || field==10 || field==13 || field==15
        P.set_bool!(id,!P.bool_at(id))
    else
        return Int32(0)
    end
    return Int32(1)
end
@inline function slider_value!(which::Int32,field::Int32,value::Float64)::Int32
    (field==4 || field==5 || field==6 || field==11) && isfinite(value) || return Int32(0)
    value=floor(clamp(value,0.0,field==11 ? 100.0 : 360.0)+0.5)
    if field==5
        value=min(value,P.number_at(P.gallery_id(which,Int32(6))))
    elseif field==6
        value=max(value,P.number_at(P.gallery_id(which,Int32(5))))
    end
    P.set_number!(P.gallery_id(which,field),value)
    return Int32(1)
end
@inline function slider_pointer!(which::Int32,field::Int32,x::Float64,left::Float64,width::Float64)::Int32
    isfinite(x) && isfinite(left) && isfinite(width) && width>0.0 || return Int32(0)
    return slider_value!(which,field,clamp((x-left)/width,0.0,1.0)*(field==11 ? 100.0 : 360.0))
end
@inline function slider_key!(which::Int32,field::Int32,key::Int32)::Int32
    (key==35 || key==36 || key==37 || key==38 || key==39 || key==40) || return Int32(0)
    current=P.number_at(P.gallery_id(which,field))
    limit=field==11 ? 100.0 : 360.0
    value=key==36 ? 0.0 : key==35 ? limit : current+(key==37 || key==40 ? -1.0 : 1.0)
    return slider_value!(which,field,value)
end
@inline function sync_theme!()::Int32
    sync=!P.bool_at(P.ROOT_SYNC)
    P.set_bool!(P.ROOT_SYNC,sync)
    if sync
        value=str(Val(:system))
    else
        window=global_handle(Val(:window));query=str(Val(Symbol("(prefers-color-scheme: dark)")))
        media=call_handle(window,Val(:matchMedia),query);dark=num(media,:matches)!=0.0
        release(media);release(query);release(window)
        value=dark ? str(Val(:dark)) : str(Val(:light))
    end
    @inline P.writeProperty(P.ROOT_THEME,value)
    release(value)
    return Int32(1)
end
end
