"""Wasm-owned picker coordinates and pointer transitions."""
module PortablePickerInput
using ..BrowserWire
using ..FractalClockKernel
using ..PickerCore
const K=FractalClockKernel
const BASE=Int32(13_950_000)
const STRIDE=Int32(112)
const HEADER=BASE+Int32(448)
@inline memory()=Ptr{UInt8}(UInt(reinterpret(UInt32,workspace())))
@inline offset(which::Int32,field::Int32)=BASE+which*STRIDE+field*Int32(8)
@inline function record(which::Int32)
    p=memory()
    which<3 && return p+offset(which,Int32(0))
    index=which-Int32(3);capacity=K.i32(p,HEADER+Int32(4));address=K.i32(p,HEADER)
    if index>=capacity
        next=max(index+Int32(1),max(Int32(16),capacity*Int32(2)))
        address=BrowserWire.foreign(Val(:wire_resize_slots),Int32,address,next*STRIDE)
        address==0 && return Ptr{UInt8}(0)
        data=Ptr{UInt8}(UInt(reinterpret(UInt32,address)))
        for i in capacity*Int32(14):next*Int32(14)-Int32(1)
            unsafe_store!(Ptr{Float64}(data),0.0,Int(i)+1)
        end
        K.i32!(p,HEADER,address);K.i32!(p,HEADER+Int32(4),next)
    end
    return Ptr{UInt8}(UInt(reinterpret(UInt32,address)))+index*STRIDE
end
@inline function ensure!(which::Int32)
    p=record(which);p==Ptr{UInt8}(0) && return nothing
    if K.f64(p,Int32(88))==0.0
        # The Gallery's initial swatch is #ff6666. Saturation is measured in
        # linear RGB, while the value coordinate is gamma encoded.
        K.f64!(p,Int32(16),0.8671316784461823)
        K.f64!(p,Int32(24),1.0)
        K.f64!(p,Int32(32),1.0)
        K.f64!(p,Int32(40),2.0)
        K.f64!(p,Int32(88),1.0)
    end
    return nothing
end
@inline function get(which::Int32,field::Int32)::Float64
    field==7 && return K.f64(memory(),HEADER+Int32(8))
    ensure!(which);p=record(which);return p==Ptr{UInt8}(0) ? 0.0 : K.f64(p,field*Int32(8))
end
@inline function set!(which::Int32,field::Int32,value::Float64)
    if field==7
        K.f64!(memory(),HEADER+Int32(8),value);return nothing
    end
    ensure!(which);p=record(which);p!=Ptr{UInt8}(0) && K.f64!(p,field*Int32(8),value);return nothing
end
@inline function toggle!(which::Int32)
    set!(which,Int32(0),get(which,Int32(0))==0.0 ? 1.0 : 0.0);return nothing
end
@inline function from_rgb!(which::Int32,rgb::Int32,alpha::Float64,additive::Bool)
    r=(rgb>>16)&Int32(255);g=(rgb>>8)&Int32(255);b=rgb&Int32(255)
    h,s,v=PickerCore.picker_rgb8_to_hsv(r,g,b)
    # Preserve hue when a gray or black color is supplied.
    s>0.0 && v>0.0 && set!(which,Int32(1),h)
    set!(which,Int32(2),s);set!(which,Int32(3),PickerCore.picker_linear_to_srgb(v))
    set!(which,Int32(4),clamp(alpha,0.0,1.0));set!(which,Int32(6),additive ? 1.0 : 0.0)
    return nothing
end
@inline function rgb(which::Int32)::Int32
    h=get(which,Int32(1));s=get(which,Int32(2));v=PickerCore.picker_srgb_to_linear(get(which,Int32(3)))
    r,g,b=PickerCore.picker_hsv_to_rgb8(h,s,v)
    return (Int32(r)<<16)|(Int32(g)<<8)|Int32(b)
end
@inline function classify(hit::Int32)::Int32
    keyeq(hit,:key,Val(Symbol("picker-sv"))) && return Int32(1)
    keyeq(hit,:key,Val(Symbol("picker-hue"))) && return Int32(2)
    keyeq(hit,:key,Val(Symbol("picker-alpha"))) && return Int32(3)
    keyeq(hit,:key,Val(Symbol("picker-close"))) && return Int32(4)
    keyeq(hit,:key,Val(Symbol("picker-u8"))) && return Int32(5)
    keyeq(hit,:key,Val(Symbol("picker-normal"))) && return Int32(6)
    keyeq(hit,:key,Val(Symbol("picker-additive"))) && return Int32(7)
    keyeq(hit,:key,Val(Symbol("picker-panel"))) && return Int32(8)
    keyeq(hit,:key,Val(Symbol("picker-copy"))) && return Int32(9)
    keyeq(hit,:key,Val(Symbol("picker-r"))) && return Int32(10)
    keyeq(hit,:key,Val(Symbol("picker-g"))) && return Int32(11)
    keyeq(hit,:key,Val(Symbol("picker-b"))) && return Int32(12)
    keyeq(hit,:key,Val(Symbol("picker-a"))) && return Int32(13)
    return Int32(0)
end
@inline function numeric!(which::Int32,part::Int32,value::Float64)
    if part==13
        set!(which,Int32(4),get(which,Int32(7))==0.0 ? clamp(value/255.0,0.0,1.0) : clamp(value,0.0,1.0))
    elseif get(which,Int32(7))==0.0
        packed=rgb(which);shift=(Int32(12)-part)*Int32(8)
        channel=Base.unsafe_trunc(Int32,clamp(value,0.0,255.0)+0.5)
        packed=(packed & ~(Int32(255)<<shift)) | (channel<<shift)
        from_rgb!(which,packed,get(which,Int32(4)),get(which,Int32(6))!=0.0)
    else
        h=get(which,Int32(1));s=get(which,Int32(2));v=PickerCore.picker_srgb_to_linear(get(which,Int32(3)))
        r,g,b=PickerCore.picker_hsv_to_rgb(h,s,v);v2=clamp(value,0.0,1.0)
        part==10 && (r=v2);part==11 && (g=v2);part==12 && (b=v2)
        nh,ns,nv=PickerCore.picker_rgb_to_hsv(r,g,b)
        ns>0.0 && nv>0.0 && set!(which,Int32(1),nh)
        set!(which,Int32(2),ns);set!(which,Int32(3),PickerCore.picker_linear_to_srgb(nv))
    end
    return nothing
end
@inline function numeric_value(which::Int32,part::Int32)::Float64
    mode=get(which,Int32(7));a=get(which,Int32(4))
    part==13 && return mode==0.0 ? floor(a*255.0+0.5) : a
    if mode==0.0
        packed=rgb(which);shift=(Int32(12)-part)*Int32(8)
        return Float64((packed>>shift)&Int32(255))
    end
    h=get(which,Int32(1));s=get(which,Int32(2));v=PickerCore.picker_srgb_to_linear(get(which,Int32(3)))
    r,g,b=PickerCore.picker_hsv_to_rgb(h,s,v)
    return part==10 ? r : part==11 ? g : b
end
@inline function copy!(which::Int32)
    color=rgb(which);mode=get(which,Int32(7));alpha=get(which,Int32(4))
    h=get(which,Int32(1));s=get(which,Int32(2));v=PickerCore.picker_srgb_to_linear(get(which,Int32(3)))
    r,g,b=PickerCore.picker_hsv_to_rgb(h,s,v)
    text=str(Val(Symbol("")));separator=str(Val(Symbol(", ")));precision=number(3.0)
    count=get(which,Int32(5))==0.0 || get(which,Int32(6))!=0.0 ? Int32(3) : Int32(4)
    for i in Int32(1):count
        x=mode==0.0 ? (i==1 ? Float64((color>>16)&255) : i==2 ? Float64((color>>8)&255) : i==3 ? Float64(color&255) : floor(alpha*255.0+0.5)) : (i==1 ? r : i==2 ? g : i==3 ? b : alpha)
        value=number(x);part=mode==0.0 ? call_handle(value,Val(:toString)) : call_handle(value,Val(:toFixed),precision)
        if i>1
            next=call_handle(text,Val(:concat),separator);release(text);text=next
        end
        next=call_handle(text,Val(:concat),part);release(text);text=next;release(part);release(value)
    end
    navigator=global_handle(Val(:navigator));clipboard=handle(navigator,Val(:clipboard))
    if clipboard!=Int32(2) && clipboard!=Int32(4)
        promise=call_handle(clipboard,Val(:writeText),text);release(promise)
    end
    release(clipboard);release(navigator);release(text);release(separator);release(precision)
    return nothing
end
@inline function pointer!(which::Int32,part::Int32,x::Float64,y::Float64,left::Float64,top::Float64,width::Float64,height::Float64)
    (width>0 && height>0) || return nothing
    u=clamp((x-left)/width,0.0,1.0);v=clamp((y-top)/height,0.0,1.0)
    if part==1
        set!(which,Int32(2),u);set!(which,Int32(3),1.0-v)
    elseif part==2
        set!(which,Int32(1),u)
    elseif part==3
        set!(which,Int32(4),u)
    elseif part==4
        set!(which,Int32(0),0.0)
    elseif part==5
        set!(which,Int32(7),1.0-get(which,Int32(7)))
    elseif part==6 || part==7
        set!(which,Int32(6),Float64(part-Int32(6)))
    elseif part==14
        toggle!(which)
    end
    return nothing
end
end
